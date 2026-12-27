import SwiftUI

/// The message that is lifted out of the chat, and where it came from.
@MainActor
final class MessageStage: ObservableObject {
    @Published var row: ChatRow?
    @Published var home = CGRect.zero
    private var handle: RowHandle?

    func raise(_ row: ChatRow, _ handle: RowHandle) {
        guard let frame = handle.frame else { return }
        self.handle = handle
        home = frame
        self.row = row
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// The chat may have moved meanwhile, as when the keyboard went away.
    func findHome() { if let frame = handle?.frame { home = frame } }
}

/// The lifted message with reactions above it and its actions below.
struct MessageStageView: View {
    @ObservedObject var stage: MessageStage
    let thread: ChatThread
    let myId: String?
    let canWrite: Bool
    let onReply: (Message) -> Void

    @Environment(\.look) private var look
    @State private var isUp = false
    @State private var showsAllEmoji = false

    private static let emoji = ["👍", "❤️", "😂", "🎉", "🙏", "😮"]
    private static let rowHeight: CGFloat = 48

    private struct Action: Identifiable {
        let title: String
        let icon: Icon
        var isRed = false
        let run: () -> Void
        var id: String { title }
    }

    var body: some View {
        GeometryReader { space in
            if let row = stage.row { lifted(row, space.size, space.safeAreaInsets) }
        }
        .ignoresSafeArea(.keyboard)
    }

    private func lifted(_ row: ChatRow, _ size: CGSize, _ safe: EdgeInsets) -> some View {
        let actions = actions(row.message)
        // people react to what the team says, not to themselves
        let canReact = !row.message.isMine && !row.message.isLocal
        let top = safe.top + (canReact ? 74 : 16)
        let room = size.height + safe.top + safe.bottom - top - CGFloat(actions.count) * Self.rowHeight - safe.bottom - 32
        let scale = min(1, room / max(stage.home.height, 1)), height = stage.home.height * scale
        let y = isUp ? min(max(stage.home.minY, top), top + room - height) : stage.home.minY
        let isRight = row.side == .mine
        let side: Alignment = isRight ? .topTrailing : .topLeading

        return ZStack(alignment: .topLeading) {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.12))
                .opacity(isUp ? 1 : 0)
                .contentShape(Rectangle())
                .onTapGesture { close() }
                .accessibilityLabel("Close")
                .accessibilityAddTraits(.isButton)

            BubbleContent(row: row)
                .frame(width: stage.home.width, height: stage.home.height)
                .allowsHitTesting(false)
                .scaleEffect(isUp ? scale : 1, anchor: isRight ? .topTrailing : .topLeading)
                .offset(x: stage.home.minX, y: y)

            if canReact {
                reactionBar(row.message)
                    .scaleEffect(isUp ? 1 : 0.3, anchor: isRight ? .bottomTrailing : .bottomLeading)
                    .opacity(isUp ? 1 : 0)
                    .frame(maxWidth: .infinity, alignment: side)
                    .padding(.horizontal, 14)
                    .offset(y: y - 62)
            }

            menu(actions)
                .scaleEffect(isUp ? 1 : 0.3, anchor: isRight ? .topTrailing : .topLeading)
                .opacity(isUp ? 1 : 0)
                .frame(maxWidth: .infinity, alignment: side)
                .padding(.horizontal, 14)
                .offset(y: y + (isUp ? height : stage.home.height) + 12)
        }
        .ignoresSafeArea()
        .onAppear { withAnimation(.spring(response: 0.36, dampingFraction: 0.76)) { isUp = true } }
        .sheet(isPresented: $showsAllEmoji) {
            EmojiSheet { emoji in
                showsAllEmoji = false
                close { thread.react(row.message, emoji) }
            }
            .environment(\.look, look)
        }
    }

    private func reactionBar(_ message: Message) -> some View {
        let mine = message.reactions.first { $0.value.contains(myId ?? "") }?.key
        return HStack(spacing: 2) {
            ForEach(Self.emoji, id: \.self) { emoji in
                Button {
                    Haptics.tap()
                    close { thread.react(message, emoji) }
                } label: {
                    Text(emoji).font(.system(size: 27)).frame(width: 44, height: 44).background(emoji == mine ? look.soft : .clear, in: Circle())
                }
                .buttonStyle(PressStyle(scale: 1.25))
                .accessibilityLabel("React with \(emoji)")
            }
            Button { showsAllEmoji = true } label: {
                IconView(.plus, 19).foregroundColor(.secondary).frame(width: 38, height: 38).background(look.fill, in: Circle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("More emoji")
        }
        .padding(5)
        .padding(.trailing, 3)
        .glass(in: Capsule())
    }

    private func menu(_ actions: [Action]) -> some View {
        VStack(spacing: 0) {
            ForEach(actions) { action in
                Button(action: action.run) {
                    HStack {
                        Text(action.title).font(.text(17, .semibold))
                        Spacer()
                        IconView(action.icon, 21)
                    }
                    .foregroundColor(action.isRed ? look.late : .primary)
                    .padding(.horizontal, 18)
                    .frame(height: Self.rowHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.98))
            }
        }
        .frame(width: 236)
        .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .opacity(actions.isEmpty ? 0 : 1)
    }

    private func actions(_ message: Message) -> [Action] {
        var list: [Action] = []
        if message.delivery == .failed { list.append(Action(title: "Try again", icon: .again) { close { thread.retry(message.id) } }) }
        if !message.isLocal, canWrite { list.append(Action(title: "Reply", icon: .reply) { close { onReply(message) } }) }
        if !message.caption.isEmpty {
            list.append(Action(title: "Copy", icon: .copy) {
                UIPasteboard.general.string = message.caption
                Haptics.done()
                close()
            })
        }
        if message.delivery == .failed { list.append(Action(title: "Remove", icon: .trash, isRed: true) { close { thread.discard(message.id) } }) }
        return list
    }

    private func close(then run: @escaping () -> Void = {}) {
        stage.findHome()
        withAnimation(.easeOut(duration: 0.22)) { isUp = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.23) {
            stage.row = nil
            run()
        }
    }
}

struct EmojiSheet: View {
    let onPick: (String) -> Void
    @Environment(\.look) private var look

    private static let groups: [(String, String)] = [
        ("Smileys", "😀😃😄😁😆😅😂🤣😊😇🙂😉😍🥰😘😋😎🤩🥳🤔🤗🤭😐😌😴😢😭😤😡🥺😱😳🤯😬🙄"),
        ("Hands", "👍👎👌✌️🤞🤝👏🙌🙏💪👋🤙👇👆👉👈✍️🫶"),
        ("Hearts", "❤️🧡💛💚💙💜🖤🤍💔💯✨🔥⭐️🎉🎊🎁🏆"),
        ("Things", "✅❌⚠️❓❗️⏰📌📎📷📞💬💡💳💰📦🚀🛠️🔒🔑🐛☕️🍕"),
    ]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 46))], spacing: 6) {
                ForEach(Self.groups, id: \.0) { group in
                    Section {
                        ForEach(Array(group.1).map(String.init), id: \.self) { emoji in
                            Button { onPick(emoji) } label: { Text(emoji).font(.system(size: 31)).frame(width: 46, height: 46) }
                                .buttonStyle(PressStyle(scale: 1.2))
                        }
                    } header: {
                        Text(group.0).font(.text(14, .bold)).foregroundColor(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 10)
                    }
                }
            }
            .padding(18)
        }
        .background(look.page.ignoresSafeArea())
        .halfSheet()
    }
}

extension View {
    /// Half the screen, and more when pulled up. Older phones show all of it.
    @ViewBuilder
    func halfSheet(large: Bool = true) -> some View {
        if #available(iOS 16, *) {
            presentationDetents(large ? [.medium, .large] : [.medium]).presentationDragIndicator(.visible)
        } else {
            self
        }
    }
}
