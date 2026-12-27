import QuickLook
import SwiftUI

/// One conversation.
struct ChatScreen: View {
    @ObservedObject var store: ChatStore
    @ObservedObject var thread: ChatThread
    let guide: Guide
    var startsWriting = false

    @StateObject private var stage = MessageStage()
    @StateObject private var scroll = ScrollWatch()
    @StateObject private var touches = Touches()
    @StateObject private var lines = Lines()
    @Environment(\.look) private var look
    @Namespace private var photoSpace
    @State private var barHeight: CGFloat = 60
    @State private var keyboard: CGFloat = 34
    @State private var focusRequest = 0
    @State private var quoteRequest: String?
    @State private var photo: OpenPhoto?
    @State private var file: URL?
    @State private var isOpeningFile = false
    @State private var isSlow = false

    private struct OpenPhoto: Identifiable { let id: String }

    /// Keeps the rows until the messages change, as the keyboard asks for them on every frame.
    private final class Lines: ObservableObject {
        private var messages: [Message] = []
        private var talkingTo = ""
        private var days: [ChatDay] = []

        func days(_ messages: [Message], _ ids: [String: String], _ talkingTo: String) -> [ChatDay] {
            if messages != self.messages || talkingTo != self.talkingTo {
                self.messages = messages
                self.talkingTo = talkingTo
                days = Timeline.days(messages, rowIds: ids, talkingTo: talkingTo)
            }
            return days
        }
    }

    private var room: Room? { thread.room }
    /// How high the message box stands: on the phone's edge, or just above the keyboard.
    private var lift: CGFloat { keyboard > 100 ? keyboard + 8 : max(keyboard, 8) }
    private var isClosed: Bool { room?.status.isClosed ?? false }
    private var name: String { room?.assignee?.name ?? store.workspace?.name ?? "Support" }
    private var days: [ChatDay] { lines.days(thread.messages, thread.rowIds, name) }

    var body: some View {
        GeometryReader { space in
            let top = space.safeAreaInsets.top + 60, bottom = barHeight + lift
            ZStack(alignment: .top) {
                look.page
                ChatList(
                    days: days, myId: store.visitor?.id, isTyping: thread.isAgentTyping, hasOlder: thread.hasOlder, raised: stage.row?.id,
                    topInset: top, bottomInset: bottom, scroll: scroll, touches: touches, actions: actions, onOlder: thread.loadOlder, quoteRequest: $quoteRequest
                )
                if days.isEmpty { empty.padding(.top, top).padding(.bottom, bottom).frame(maxHeight: .infinity) }
                EdgeBlur().frame(height: top + 14)
                BarBack(draft: thread.draft, isClosed: isClosed).frame(height: bottom).frame(maxHeight: .infinity, alignment: .bottom)
                bar.onSize { barHeight = $0.height }.padding(.bottom, lift).frame(maxHeight: .infinity, alignment: .bottom)
                header.padding(.top, space.safeAreaInsets.top + 4)
                toast.padding(.top, top)
                if isOpeningFile { Spinner(size: 26).padding(20).glass(in: Circle()).frame(maxHeight: .infinity) }
                if stage.row != nil { MessageStageView(stage: stage, thread: thread, myId: store.visitor?.id, canWrite: !isClosed, onReply: reply).accessibilityElement(children: .contain).accessibilityAddTraits(.isModal) }
            }
            .ignoresSafeArea()
        }
        .background { KeyboardWatch(onChange: keyboardMoved).ignoresSafeArea() }
        .ignoresSafeArea(.keyboard)
        .environment(\.photoSpace, photoSpace)
        .fullScreenCover(item: $photo) { open in
            PhotoViewer(photos: photos, first: open.id, canReply: !isClosed, onReply: reply)
                .environment(\.look, look)
                .grows(from: open.id, photoSpace)
        }
        .quickLookPreview($file)
        .sheet(isPresented: $thread.asksRating) {
            RatingSheet(thread: thread, person: room?.assignee?.name ?? store.workspace?.name).environment(\.look, look)
        }
        .onAppear {
            thread.appeared()
            let touches = touches
            touches.onHold = { row, handle in stage.raise(row, handle) }
            touches.onReply = { message in reply(message) }
            scroll.dayAtTop = { [weak touches] in touches?.day(below: 120) }
            if startsWriting, thread.messages.isEmpty { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focusRequest += 1 } }
        }
        .onDisappear {
            thread.left()
            VoicePlayback.shared.stop()
        }
        .onChange(of: isClosed) { touches.canWrite = !$0 }
        .task(id: thread.notice) {
            guard thread.notice != nil else { return }
            Haptics.failed()
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            if !Task.isCancelled { withAnimation(.soft) { thread.notice = nil } }
        }
    }

    private func keyboardMoved(_ height: CGFloat, _ isAnimated: Bool) {
        if isAnimated { withAnimation(.keyboard) { keyboard = height } } else { keyboard = height }
    }

    // MARK: Parts

    private var status: String {
        if store.isOffline { return "Waiting for network…" }
        if thread.isAgentTyping { return "typing…" }
        if isClosed { return "Closed" }
        guard let time = store.workspace?.replyTime else { return "Support" }
        return "Replies in \(time.lowercased())"
    }

    private var header: some View {
        HStack {
            RoundButton(name: "Back", icon: .chevronLeft) { guide.back() }
            Spacer()
            Color.clear.frame(width: 44, height: 44)
        }
        .overlay {
            HStack(spacing: 9) {
                if let person = room?.assignee {
                    Face(name: person.name, url: person.avatarUrl, size: 36)
                } else if let workspace = store.workspace {
                    CompanyMark(workspace: workspace, size: 36)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.fixed(16, .bold)).lineLimit(1)
                    Text(status).font(.fixed(13)).foregroundColor(thread.isAgentTyping && !store.isOffline ? look.accent : .secondary).lineLimit(1)
                        .id(status).transition(.opacity)
                }
            }
            .animation(.soft, value: status)
            .padding(.leading, 4)
            .padding(.trailing, 16)
            .frame(height: 44)
            .glass(in: Capsule())
            .frame(maxWidth: 236)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
        .padding(.horizontal, 16)
    }

    private var bar: some View {
        ZStack(alignment: .bottom) {
            if isClosed {
                closed.transition(.opacity.combined(with: .move(edge: .bottom)))
            } else {
                Composer(draft: thread.draft, thread: thread, focusRequest: $focusRequest).transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.soft, value: isClosed)
    }

    private var closed: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                IconView(.checkCircle, 20).foregroundColor(look.accent)
                Text("This chat is closed").font(.text(15, .bold))
                Spacer()
                if let rating = room?.rating {
                    Stars(value: rating, size: 15)
                } else {
                    Button("Rate it") { thread.asksRating = true }.font(.text(15, .bold)).foregroundColor(look.accent).frame(minHeight: 36)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(minHeight: 48)
            .glass(in: Capsule())
            Button("Start a new chat") { guide.replaceWithNewChat() }.buttonStyle(BrandButtonStyle())
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
    }

    private var toast: some View {
        ZStack {
            if let notice = thread.notice {
                Text(notice)
                    .font(.text(15, .semibold))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .glass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .onTapGesture { thread.notice = nil }
            }
        }
        .animation(.soft, value: thread.notice)
    }

    @ViewBuilder
    private var empty: some View {
        if thread.roomId == nil, let workspace = store.workspace {
            VStack(spacing: 10) {
                if workspace.showsAvatars, !workspace.agentAvatars.isEmpty { Faces(urls: workspace.agentAvatars, size: 46, back: look.page) } else { CompanyMark(workspace: workspace, size: 64) }
                Text(workspace.welcome).font(.text(20, .bold)).padding(.top, 6)
                if let time = workspace.replyTime { Text("\(workspace.replyTimeLabel): \(time)").font(.text(15.5)).foregroundColor(.secondary) }
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 40)
        } else if let problem = thread.problem {
            Notice(icon: .unlink, title: "Can't load this chat", text: problem.message, action: "Try again") { thread.refresh() }
        } else if thread.isLoading {
            // most chats are here before anyone needs a spinner
            Spinner(size: 26).foregroundColor(.secondary).opacity(isSlow ? 1 : 0).task {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if !Task.isCancelled { withAnimation { isSlow = true } }
            }
        } else {
            Notice(icon: .message, title: "No messages yet", text: "Say hello and tell us what you need.")
        }
    }

    // MARK: Doing things

    private func reply(_ message: Message) {
        thread.draft.answering = message
        focusRequest += 1
    }

    private var actions: ChatActions {
        ChatActions(
            retry: { thread.retry($0.id) },
            react: { thread.react($0, $1) },
            open: open,
            openQuote: { quoteRequest = $0 }
        )
    }

    private var photos: [ChatRow] { days.flatMap(\.rows).reversed().filter { $0.message.kind == .image && !$0.message.isDeleted && $0.message.shownUrl != nil } }

    private func open(_ message: Message) {
        // the end of a long press is not a tap
        guard stage.row == nil else { return }
        if message.kind == .image {
            guard let row = photos.first(where: { $0.message.id == message.id }) else { return }
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            photo = OpenPhoto(id: row.id)
            return
        }
        guard let url = message.shownUrl, !isOpeningFile else { return }
        isOpeningFile = true
        Task {
            defer { isOpeningFile = false }
            do { file = try await DocumentStore.shared.file(url) } catch { thread.notice = "This document can't be opened right now." }
        }
    }
}

/// Behind the message box: soft, or solid down to the edge while a message is
/// being answered.
private struct BarBack: View {
    @ObservedObject var draft: Draft
    let isClosed: Bool
    @Environment(\.look) private var look

    var body: some View {
        ZStack {
            if draft.answering != nil, !isClosed { look.panel.transition(.opacity) } else { EdgeBlur(edge: .bottom).padding(.top, -16) }
        }
        .animation(.quick, value: draft.answering?.id)
        .allowsHitTesting(false)
    }
}

struct Stars: View {
    let value: Int
    let size: CGFloat
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: size / 7) {
            ForEach(1...5, id: \.self) { i in IconView(.star, size).foregroundColor(i <= value ? look.star : look.fillStrong) }
        }
        .accessibilityElement()
        .accessibilityLabel("Rated \(value) out of 5")
    }
}

/// Asks how it went once a chat is closed.
struct RatingSheet: View {
    let thread: ChatThread
    let person: String?

    @Environment(\.look) private var look
    @Environment(\.dismiss) private var dismiss
    @State private var stars = 0
    @State private var comment = ""
    @State private var isSending = false
    @State private var isDone = false
    @State private var failed = false
    @FocusState private var isWriting: Bool

    private static let words = ["Tap a star", "Very poor", "Not great", "It was okay", "Good", "Excellent"]

    var body: some View {
        VStack(spacing: 0) {
            if isDone { thanks } else { form }
        }
        .padding(.horizontal, 22)
        .padding(.top, 38)
        .padding(.bottom, isWriting ? 12 : 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isDone ? .center : .top)
        .background(look.page.ignoresSafeArea().onTapGesture { isWriting = false })
        .halfSheet(large: false)
    }

    private var form: some View {
        Group {
            VStack(spacing: 5) {
                Text("How did we do?").font(.title(26))
                Text(person.map { "Rate your chat with \($0)" } ?? "Rate your chat").font(.text(16)).foregroundColor(.secondary)
            }
            HStack(spacing: 4) {
                ForEach(1...5, id: \.self) { i in
                    Button {
                        Haptics.tap()
                        withAnimation(.bounce) { stars = i }
                    } label: {
                        IconView(.star, 46).foregroundColor(i <= stars ? look.star : look.fillStrong).scaleEffect(i == stars ? 1.14 : 1).frame(width: 58, height: 58)
                    }
                    .buttonStyle(PressStyle(scale: 0.85))
                    .accessibilityLabel("\(i) \(i == 1 ? "star" : "stars")")
                    .accessibilityAddTraits(i == stars ? .isSelected : [])
                }
            }
            .padding(.top, 20)
            Text(Self.words[stars]).font(.text(16, stars == 0 ? .regular : .bold)).foregroundColor(stars == 0 ? .secondary : look.accent).padding(.top, 6).padding(.bottom, 20)
            ZStack(alignment: .topLeading) {
                if comment.isEmpty { Text("Tell us more, if you like").foregroundColor(.secondary).padding(.horizontal, 5).padding(.vertical, 8) }
                TextEditor(text: $comment).focused($isWriting).clearEditor().tint(look.accent)
            }
            .font(.text(16.5))
            // takes the room that is left, down to the button
            .frame(maxHeight: .infinity)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(look.fill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            if failed { Text("That could not be sent. Please try again.").font(.text(14.5)).foregroundColor(look.late).padding(.top, 10) }
            Button(action: send) { if isSending { Spinner() } else { Text("Send") } }
                .buttonStyle(BrandButtonStyle())
                .disabled(stars == 0 || isSending)
                .padding(.top, 16)
        }
    }

    private var thanks: some View {
        VStack(spacing: 10) {
            IconView(.check, 34).foregroundColor(look.onBrand).frame(width: 78, height: 78).background(look.gradient, in: Circle())
            Text("Thank you").font(.title(24)).padding(.top, 6)
            Text("Your feedback helps us do better.").font(.text(16)).foregroundColor(.secondary)
        }
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }

    private func send() {
        isWriting = false
        isSending = true
        failed = false
        Task {
            let isSaved = await thread.rate(stars, comment: comment)
            isSending = false
            guard isSaved else { failed = true; return Haptics.failed() }
            Haptics.done()
            withAnimation(.bounce) { isDone = true }
            try? await Task.sleep(nanoseconds: 1_400_000_000)
            dismiss()
        }
    }
}

private extension View {
    @ViewBuilder
    func clearEditor() -> some View {
        if #available(iOS 16, *) { scrollContentBackground(.hidden) } else { onAppear { UITextView.appearance().backgroundColor = .clear } }
    }
}
