import Combine
import SwiftUI

/// Moves between the pages.
@MainActor
final class Guide {
    fileprivate weak var controller: TalqController?
    private let store: ChatStore

    init(store: ChatStore) { self.store = store }

    func close() { controller?.leave() }

    /// The first page's bar lies on the company's colour, or on glass.
    func setBar(onHero isOnHero: Bool, ink: Color) { controller?.homeBar.set(onHero: isOnHero, ink: ink) }

    /// Takes the bar away while something lies over the whole page.
    func coverBar(_ isCovered: Bool) {
        guard let bar = controller?.navigationBar else { return }
        UIView.animate(withDuration: 0.2) { bar.alpha = isCovered ? 0 : 1 }
    }

    /// How the clock and battery look over the first page.
    func colorStatusBar(_ style: UIStatusBarStyle) {
        guard let home = controller?.viewControllers.first as? PageHost, home.barStyle != style else { return }
        home.barStyle = style
        UIView.animate(withDuration: 0.2) { home.setNeedsStatusBarAppearanceUpdate() }
    }

    func showChats() { push(ChatsScreen(store: store, guide: self), "Your chats") }
    func showHelp() { push(HelpScreen(store: store, guide: self), helpTitle) }
    func open(_ faq: Faq) { push(ArticleScreen(store: store, faq: faq, guide: self), helpTitle) }
    private var helpTitle: String { store.workspace?.faqTitle ?? "Help" }

    func open(_ roomId: String, animated: Bool = true) {
        guard store.openThread?.roomId != roomId || controller?.topViewController is ChatHost == false else { return }
        push(chat(store.thread(roomId), writes: false), animated: animated)
    }

    func newChat() { push(chat(store.newThread(), writes: true)) }

    /// The closed chat makes way, so going back leads to the list.
    func replaceWithNewChat() {
        guard let controller else { return }
        controller.setViewControllers(controller.viewControllers.dropLast() + [chat(store.newThread(), writes: true)], animated: true)
    }

    private func chat(_ thread: ChatThread, writes: Bool) -> ChatHost {
        let store = store
        let arrival = writes ? Arrival() : nil
        let page = ChatHost(AnyView(Dressed(store: store) { ChatScreen(store: store, thread: thread, guide: self, arrival: arrival) }))
        page.arrival = arrival
        page.navigationItem.titleView = BarView(maxWidth: 236, changes: [store.objectWillChange, thread.objectWillChange]) {
            Dressed(store: store) { ChatTitle(store: store, thread: thread) }
        }
        return page
    }

    private func push<V: View>(_ view: V, _ title: String) {
        let page = PageHost(AnyView(Dressed(store: store) { view }))
        page.navigationItem.title = title
        push(page)
    }

    private func push(_ page: UIViewController, animated: Bool = true) {
        controller?.pushViewController(page, animated: animated)
    }
}

/// One page.
class PageHost: UIHostingController<AnyView> {
    var barStyle = UIStatusBarStyle.default
    override var preferredStatusBarStyle: UIStatusBarStyle { barStyle }

    init(_ view: AnyView) {
        super.init(rootView: view)
        self.view.backgroundColor = .clear
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.backButtonDisplayMode = .minimal
    }

    @available(*, unavailable)
    @MainActor required dynamic init?(coder: NSCoder) { fatalError() }

    /// A sheet over a full-screen page is not found by VoiceOver until the
    /// page stops claiming all of its attention.
    override func present(_ page: UIViewController, animated: Bool, completion: (() -> Void)? = nil) {
        super.present(page, animated: animated, completion: completion)
        var under = view.superview
        while let here = under, !(here is UIWindow) {
            here.accessibilityViewIsModal = false
            under = here.superview
        }
        page.presentationController?.containerView?.accessibilityViewIsModal = true
    }
}

/// Whether a page has finished sliding in. A keyboard asked for before then
/// slides in from the side after it, instead of coming up from the bottom.
@MainActor
final class Arrival: ObservableObject {
    @Published fileprivate(set) var isHere = false
}

/// A chat page, told apart from the others.
final class ChatHost: PageHost {
    fileprivate var arrival: Arrival?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // once only: coming back to the page leaves the keyboard as it was
        arrival?.isHere = true
        arrival = nil
    }
}

/// Gives a page the company's colours, and changes them when the company does.
struct Dressed<Content: View>: View {
    @ObservedObject var store: ChatStore
    @ViewBuilder let content: () -> Content

    var body: some View {
        content().environment(\.look, Look(store.workspace?.primaryColor ?? ""))
    }
}

/// SwiftUI inside the phone's own bar, as large as what it shows.
final class BarView: UIView {
    private let host: UIHostingController<AnyView>
    private let maxWidth: CGFloat
    private var watching: Set<AnyCancellable> = []

    init<V: View>(maxWidth: CGFloat, changes: [ObservableObjectPublisher], @ViewBuilder _ content: () -> V) {
        host = UIHostingController(rootView: AnyView(content()))
        self.maxWidth = maxWidth
        super.init(frame: .zero)
        host.view.backgroundColor = .clear
        if #available(iOS 16.4, *) { host.safeAreaRegions = [] }
        addSubview(host.view)
        // told before the change, so look once it is there, and again when it has been drawn
        let told = Publishers.MergeMany(changes)
        told.receive(on: DispatchQueue.main).sink { [weak self] in self?.fit() }.store(in: &watching)
        told.debounce(for: .milliseconds(80), scheduler: DispatchQueue.main).sink { [weak self] in self?.fit() }.store(in: &watching)
        fit()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var wanted: CGSize {
        let size = host.sizeThatFits(in: CGSize(width: maxWidth, height: 44))
        return CGSize(width: min(size.width.rounded(.up), maxWidth), height: 44)
    }

    private func fit() {
        let size = wanted
        guard size != bounds.size else { return }
        bounds.size = size
        invalidateIntrinsicContentSize()
        superview?.setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize { wanted }
    override func sizeThatFits(_ size: CGSize) -> CGSize { wanted }

    override func layoutSubviews() {
        super.layoutSubviews()
        host.view.frame = bounds
    }
}

/// What stands in the bar over the first page: who this is, and a way out.
@MainActor
final class HomeBar: ObservableObject {
    @Published private(set) var isOnHero = true
    @Published private(set) var ink = Color.white
    fileprivate let brand: UIBarButtonItem
    fileprivate let close: UIBarButtonItem
    private static let plain = Icon.close.picture(22)
    private static let onHero = Icon.close.picture(22, circle: 44)

    fileprivate init(store: ChatStore, onClose: @escaping () -> Void) {
        brand = UIBarButtonItem()
        close = UIBarButtonItem(primaryAction: UIAction(image: Self.onHero) { _ in onClose() })
        close.accessibilityLabel = "Close"
        brand.customView = BarView(maxWidth: 250, changes: [store.objectWillChange]) {
            Dressed(store: store) { HomeBrand(store: store, bar: self) }
        }
        dress()
    }

    fileprivate func set(onHero: Bool, ink: Color) {
        guard onHero != isOnHero || ink != self.ink else { return }
        isOnHero = onHero
        self.ink = ink
        dress()
    }

    private func dress() {
        close.tintColor = isOnHero ? UIColor(ink) : .label
        // on the colour a faint circle, elsewhere the glass every button gets
        close.image = isOnHero ? Self.onHero : Self.plain
        #if compiler(>=6.2)
        if #available(iOS 26, *) { [brand, close].forEach { $0.hidesSharedBackground = isOnHero } }
        #endif
    }
}

/// The whole chat, ready to be shown or put inside another screen.
final class TalqController: UINavigationController {
    let guide: Guide
    fileprivate private(set) lazy var homeBar = HomeBar(store: store) { [weak self] in self?.leave() }
    private let store: ChatStore
    private let outsideTap = OutsideTap()
    var onClose: (() -> Void)?
    /// Put inside the app's own screen, which then decides what closing means.
    var onLeave: (() -> Void)?

    init(store: ChatStore, roomId: String?) {
        self.store = store
        guide = Guide(store: store)
        super.init(nibName: nil, bundle: nil)
        guide.controller = self
        let look = UINavigationBarAppearance()
        look.configureWithTransparentBackground()
        look.titleTextAttributes = [.font: UIFont.bar]
        navigationBar.standardAppearance = look
        navigationBar.compactAppearance = look
        navigationBar.scrollEdgeAppearance = look
        navigationBar.tintColor = .label
        let guide = guide
        let home = PageHost(AnyView(Dressed(store: store) { HomeScreen(store: store, guide: guide) }))
        home.navigationItem.backButtonTitle = "Home"
        home.navigationItem.leftBarButtonItem = homeBar.brand
        home.navigationItem.rightBarButtonItem = homeBar.close
        viewControllers = [home]
        if let roomId { guide.open(roomId, animated: false) }
        // Over the app and not in place of it: apps written in Flutter would
        // take it for going to the background, and some then lock themselves.
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var childForStatusBarStyle: UIViewController? { topViewController }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        outsideTap.start(in: view.window)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        outsideTap.stop()
        if isBeingDismissed { onClose?() }
    }

    func leave() {
        if let onLeave { return onLeave() }
        dismiss(animated: true)
    }
}
