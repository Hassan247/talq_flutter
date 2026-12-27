import SwiftUI

/// The first page: a welcome, the latest chats, and quick answers.
struct HomeScreen: View {
    @ObservedObject var store: ChatStore
    let guide: Guide
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme
    /// The first card has come up to the bar, so what is in it needs glass behind it.
    @State private var isPastHero = false
    @State private var hasArrived = false
    @State private var heroHeight: CGFloat = 0
    @State private var cardsHeight: CGFloat = 0

    private static let shownChats = 2
    /// How far the first card lies over the colour.
    private static let cardLift: CGFloat = 44
    /// Between the bar and the first card, once the welcome has gone.
    private static let gap: CGFloat = 8
    /// Between the bar and the welcome.
    private static let wordsTop: CGFloat = 32
    private var isOnHero: Bool { store.workspace != nil && !isPastHero }

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .top) {
                look.page
                if let workspace = store.workspace {
                    page(workspace, space.safeAreaInsets, height: space.size.height + space.safeAreaInsets.top + space.safeAreaInsets.bottom)
                } else if store.status == .needsIdentity {
                    problem(TalqError(.identityRequired))
                } else if let error = store.cannotShow {
                    problem(error)
                } else {
                    HomeGhost(top: space.safeAreaInsets.top)
                }
                EdgeBlur().frame(height: space.safeAreaInsets.top + 24).opacity(isOnHero ? 0 : 1)
            }
            .ignoresSafeArea()
            .animation(.easeOut(duration: 0.2), value: isOnHero)
        }
        .onAppear(perform: dressBar)
        .onChange(of: statusBar) { _ in dressBar() }
        .onChange(of: isOnHero) { _ in dressBar() }
        .onChange(of: look) { _ in dressBar() }
    }

    private func dressBar() {
        guide.colorStatusBar(statusBar)
        guide.setBar(onHero: isOnHero, ink: look.onHero)
    }

    private var statusBar: UIStatusBarStyle {
        !isOnHero ? .default : look.heroHasWhiteInk(scheme) ? .lightContent : .darkContent
    }

    private func problem(_ error: TalqError) -> some View {
        Notice(icon: error.code == .network ? .unlink : .alert, title: error.code == .network ? "Can't connect" : "Chat isn't available", text: error.message, action: "Try again") {
            Task { await store.start() }
        }
        .frame(maxHeight: .infinity)
    }

    private func page(_ workspace: Workspace, _ safe: EdgeInsets, height: CGFloat) -> some View {
        // how far to scroll until the first card is right under the bar
        let fold = max(0, heroHeight - Self.cardLift - safe.top - Self.gap)
        let foot = max(safe.bottom, 16) + 6
        // a page that scrolls at all can go all the way there
        let scrolls = heroHeight + cardsHeight - Self.cardLift + 30 + 20 + foot > height
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                hero(workspace, safe)
                    .onSize { heroHeight = $0.height }
                VStack(alignment: .leading, spacing: 28) {
                    start(workspace).arriving(hasArrived, 0)
                    if !store.rooms.isEmpty { chats.arriving(hasArrived, 1) }
                    if workspace.showsFaqs, !store.faqs.isEmpty { help(workspace).arriving(hasArrived, 2) }
                }
                .frame(maxWidth: 640)
                .onSize { cardsHeight = $0.height }
                .padding(.horizontal, 16)
                // the first card lies half over the colour
                .padding(.top, -Self.cardLift)
                // at the foot of the screen, however little there is above it
                Spacer(minLength: 30)
                PoweredBy().padding(.bottom, foot)
            }
            .frame(minHeight: scrolls ? height + fold : height)
        }
        .coordinateSpace(name: "home")
        .settling(at: fold)
        .plainEdges()
        .onAppear { hasArrived = true }
    }

    private func hero(_ workspace: Workspace, _ safe: EdgeInsets) -> some View {
        let words = VStack(alignment: .leading, spacing: 10) {
            Text(workspace.welcome).font(.title(34)).accessibilityAddTraits(.isHeader)
            if !workspace.subtitle.isEmpty { Text(workspace.subtitle).font(.text(17)).opacity(0.82) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .foregroundColor(look.onHero)
        return words.hidden().overlay(alignment: .topLeading) {
            // they stay behind as the page goes up, and are gone before they
            // reach the bar or the first card reaches them
            GeometryReader { space in
                let up = max(0, safe.top + Self.wordsTop - space.frame(in: .named("home")).minY)
                words.offset(y: up * 0.6).opacity(Double(1 - up / 70))
            }
        }
        .padding(.trailing, 40)
        .frame(maxWidth: 632, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, safe.top + Self.wordsTop)
        .padding(.bottom, 76)
        .frame(maxWidth: .infinity)
        .background { HeroColor() }
        .background {
            GeometryReader { space in
                Color.clear.preference(key: HeroEnd.self, value: space.frame(in: .named("home")).maxY)
            }
        }
        .onPreferenceChange(HeroEnd.self) { end in
            let isPast = end - Self.cardLift < safe.top + 12
            if isPast != isPastHero { isPastHero = isPast }
        }
    }

    private func start(_ workspace: Workspace) -> some View {
        Button { guide.newChat() } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(workspace.startLabel).font(.text(18, .bold)).foregroundColor(.primary)
                    if let time = workspace.replyTime {
                        (workspace.isWholeReplyTime ? Text(time) : Text("\(workspace.replyTimeLabel): ") + Text(time).font(.text(14.5, .bold)))
                            .font(.text(14.5)).foregroundColor(.secondary)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                IconView(.send, 23).foregroundColor(look.onBrand).frame(width: 50, height: 50).background(look.gradient, in: Circle())
            }
            .padding(.leading, 20)
            .padding(.trailing, 16)
            .padding(.vertical, 18)
            .frame(minHeight: 88)
            .card(look)
            .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.09), radius: 20, y: 10)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(PressStyle(scale: 0.98))
    }

    private var chats: some View {
        let rest = store.rooms.dropFirst(Self.shownChats)
        return VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: "Your chats", action: rest.isEmpty ? nil : "See all", count: rest.reduce(0) { $0 + $1.unread }) { guide.showChats() }
            VStack(spacing: 0) {
                ForEach(Array(store.rooms.prefix(Self.shownChats).enumerated()), id: \.element.id) { i, room in
                    if i > 0 { look.hair.frame(height: 0.5).padding(.leading, 76) }
                    ChatLine(room: room, workspace: store.workspace) { guide.open(room.id) }
                }
            }
            .card(look)
        }
    }

    private func help(_ workspace: Workspace) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title: workspace.faqTitle)
            VStack(spacing: 0) {
                Button { guide.showHelp() } label: {
                    HStack(spacing: 10) {
                        IconView(.search, 19)
                        Text(workspace.faqAllLabel).font(.text(16)).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 46)
                    .background(look.fill, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle(scale: 0.98))
                .padding(10)
                ForEach(Array(store.faqs.prefix(max(1, workspace.homeFaqCount)).enumerated()), id: \.element.id) { i, faq in
                    if i > 0 { look.hair.frame(height: 0.5).padding(.leading, 18) }
                    HelpLine(faq: faq) { guide.open(faq) }
                }
            }
            .padding(.bottom, 4)
            .card(look)
        }
    }
}

private extension View {
    /// Comes to rest with the welcome either in full or gone, never between.
    @ViewBuilder
    func settling(at fold: CGFloat) -> some View {
        if #available(iOS 17, *) { scrollTargetBehavior(Settling(fold: fold)) } else { self }
    }
}

@available(iOS 17, *)
private struct Settling: ScrollTargetBehavior {
    let fold: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let y = target.rect.minY
        guard y > 0, y < fold else { return }
        target.rect.origin.y = y < fold / 2 ? 0 : fold
    }
}

private struct HeroEnd: PreferenceKey {
    static let defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = min(value, nextValue()) }
}

private extension View {
    /// Rises into place, each part a little after the one above it.
    func arriving(_ isThere: Bool, _ order: Int) -> some View { modifier(Arriving(isThere: isThere, order: order)) }
}

private struct Arriving: ViewModifier {
    let isThere: Bool
    let order: Int
    @Environment(\.accessibilityReduceMotion) private var isStill

    func body(content: Content) -> some View {
        content
            .opacity(isThere ? 1 : 0)
            .offset(y: isThere || isStill ? 0 : 22)
            .animation(.spring(response: 0.5, dampingFraction: 0.86).delay(Double(order) * 0.06), value: isThere)
    }
}

/// The company's colour behind the welcome, with chat bubbles drifting in it.
private struct HeroColor: View {
    @Environment(\.look) private var look
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var hasDrifted = false

    var body: some View {
        GeometryReader { space in
            // grows when the page is pulled down
            let pull = max(0, space.frame(in: .named("home")).minY)
            color
                .frame(width: space.size.width, height: space.size.height + pull)
                .clipShape(RoundedFoot(radius: 34))
                .offset(y: -pull)
        }
        .animation(.easeInOut(duration: 7).repeatForever(autoreverses: true), value: hasDrifted)
        .onAppear { if !isStill { hasDrifted = true } }
        .accessibilityHidden(true)
    }

    private var color: some View {
        ZStack(alignment: .bottomTrailing) {
            LinearGradient(colors: [look.heroTop, look.hero], startPoint: .topTrailing, endPoint: .bottomLeading)
            RadialGradient(colors: [.white.opacity(0.2), .white.opacity(0)], center: .topTrailing, startRadius: 0, endRadius: 330)
            BubbleShape(tail: .right, radius: 34)
                .fill(look.onHero.opacity(0.09))
                .frame(width: 150, height: 94)
                .rotationEffect(.degrees(-9))
                .offset(x: 84, y: hasDrifted ? -150 : -138)
            BubbleShape(tail: .left, radius: 25)
                .fill(look.onHero.opacity(0.07))
                .frame(width: 96, height: 60)
                .rotationEffect(.degrees(7))
                .offset(x: -14, y: hasDrifted ? -62 : -74)
        }
    }
}

/// Square at the top, round at the bottom.
private struct RoundedFoot: Shape {
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        Path(roundedRect: CGRect(x: rect.minX, y: rect.minY - radius * 2, width: rect.width, height: rect.height + radius * 2), cornerRadius: radius, style: .continuous)
    }
}

struct SectionTitle: View {
    let title: String
    var action: String?
    /// New messages behind the action.
    var count = 0
    var onAction: () -> Void = {}
    @Environment(\.look) private var look

    var body: some View {
        HStack {
            Text(title).font(.text(19, .bold)).accessibilityAddTraits(.isHeader)
            Spacer()
            if let action {
                Button(action: onAction) {
                    HStack(spacing: 6) {
                        if count > 0 { Text("\(count)").font(.text(12.5, .bold)).foregroundColor(look.onBrand).padding(.horizontal, 6).frame(minWidth: 21, minHeight: 21).background(look.brand, in: Capsule()) }
                        Text(action).font(.text(15.5, .bold))
                        IconView(.chevronLeft, 15).rotationEffect(.degrees(180))
                    }
                    .foregroundColor(look.accent)
                    .frame(minHeight: 36)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
            }
        }
        .padding(.horizontal, 4)
    }
}

struct RowStyle: ButtonStyle {
    @Environment(\.look) private var look

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? look.fill : .clear)
    }
}

/// One chat in a list.
struct ChatLine: View {
    let room: Room
    let workspace: Workspace?
    let onTap: () -> Void
    @Environment(\.look) private var look

    private var name: String { room.assignee?.name ?? workspace?.name ?? "Support" }

    private var text: String {
        guard let last = room.lastMessage else { return "No messages yet" }
        if last.sender == .system { return Timeline.systemText(last.content) }
        return (last.isMine ? "You: " : "") + last.preview
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 13) {
                Group {
                    if let person = room.assignee { Face(name: person.name, url: person.avatarUrl, size: 48) } else if let workspace { CompanyMark(workspace: workspace, size: 48) }
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(name).font(.text(16.5, room.unread > 0 ? .bold : .semibold)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(Times.short(room.latest)).font(.text(13)).foregroundColor(room.unread > 0 ? look.accent : .secondary)
                    }
                    HStack(spacing: 8) {
                        Text(text).font(.text(15, room.unread > 0 ? .semibold : .regular)).foregroundColor(room.unread > 0 ? .primary : .secondary).lineLimit(1)
                        Spacer(minLength: 0)
                        if room.status.isClosed { Text("Closed").font(.text(12, .bold)).foregroundColor(.secondary).padding(.horizontal, 8).padding(.vertical, 2.5).background(look.fill, in: Capsule()).fixedSize() }
                        if room.unread > 0 {
                            Text("\(room.unread)").font(.text(12.5, .bold)).foregroundColor(look.onBrand).padding(.horizontal, 6).frame(minWidth: 21, minHeight: 21).background(look.brand, in: Capsule())
                        }
                    }
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
        .accessibilityElement(children: .combine)
    }
}

struct HelpLine: View {
    let faq: Faq
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                Text(faq.question).font(.text(16.5)).multilineTextAlignment(.leading)
                Spacer()
                IconView(.chevronLeft, 17).foregroundColor(.secondary).rotationEffect(.degrees(180))
            }
            .padding(.leading, 18)
            .padding(.trailing, 14)
            .padding(.vertical, 12)
            .frame(minHeight: 54)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
    }
}

struct PoweredBy: View {
    var body: some View {
        HStack(spacing: 5) {
            Text("Powered by").font(.text(13))
            IconView(.talq, 17)
            Text("Talq").font(.text(14, .bold))
        }
        .foregroundColor(.secondary)
        .accessibilityElement(children: .combine)
    }
}

private struct HomeGhost: View {
    let top: CGFloat
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                Ghost(width: 260, height: 32, corner: 10)
                Ghost(width: 190, height: 32, corner: 10)
                Ghost(width: 230, height: 15).padding(.top, 4)
            }
            .padding(.top, top + 38)
            .padding(.horizontal, 20)
            VStack(alignment: .leading, spacing: 28) {
                row(circle: 50, isLast: true).padding(20).card(look)
                VStack(spacing: 24) { row(circle: 48, isLast: false); row(circle: 48, isLast: false) }.padding(18).card(look)
            }
            .padding(.top, 34)
            .padding(.horizontal, 16)
            Spacer()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }

    private func row(circle: CGFloat, isLast: Bool) -> some View {
        HStack(spacing: 13) {
            if !isLast { Ghost(width: circle, height: circle, corner: circle / 2) }
            VStack(alignment: .leading, spacing: 9) { Ghost(width: 130); Ghost(height: 12) }
            if isLast { Spacer(); Ghost(width: circle, height: circle, corner: circle / 2) }
        }
    }
}

/// The company's mark and name in the bar.
struct HomeBrand: View {
    @ObservedObject var store: ChatStore
    @ObservedObject var bar: HomeBar

    var body: some View {
        if let workspace = store.workspace {
            HStack(spacing: 10) {
                CompanyMark(workspace: workspace, size: 34)
                VStack(alignment: .leading, spacing: 0) {
                    Text(workspace.name).font(.fixed(17, .bold)).lineLimit(1)
                    if store.isOffline { Text("Waiting for network…").font(.fixed(13)).opacity(0.75).lineLimit(1).transition(.opacity) }
                }
            }
            .foregroundColor(bar.isOnHero ? bar.ink : .primary)
            .padding(.leading, 5)
            .padding(.trailing, 14)
            .frame(height: 44)
            .olderGlass(isShown: !bar.isOnHero)
            .animation(.soft, value: store.isOffline)
            .animation(.easeOut(duration: 0.2), value: bar.isOnHero)
            .accessibilityElement(children: .combine)
        }
    }
}

/// A page under the bar.
struct Page<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.look) private var look

    var body: some View {
        GeometryReader { space in
            ZStack(alignment: .top) {
                look.page
                ScrollView(showsIndicators: false) {
                    content
                        .frame(maxWidth: 640)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 16)
                        .padding(.top, space.safeAreaInsets.top + 16)
                        .padding(.bottom, space.safeAreaInsets.bottom + 20)
                }
                .plainEdges()
                EdgeBlur().frame(height: space.safeAreaInsets.top + 24)
            }
            .ignoresSafeArea()
        }
        .ignoresSafeArea(.keyboard)
    }
}

/// Every chat.
struct ChatsScreen: View {
    @ObservedObject var store: ChatStore
    let guide: Guide
    @Environment(\.look) private var look

    var body: some View {
        Page {
            if store.rooms.isEmpty {
                Notice(icon: .message, title: store.workspace?.emptyTitle ?? "No chats yet", text: store.workspace?.emptySubtitle ?? "", action: store.workspace?.startLabel) { guide.newChat() }
                    .padding(.top, 80)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(store.rooms.enumerated()), id: \.element.id) { i, room in
                        if i > 0 { look.hair.frame(height: 0.5).padding(.leading, 76) }
                        ChatLine(room: room, workspace: store.workspace) { guide.open(room.id) }
                    }
                }
                .card(look)
            }
        }
    }
}
