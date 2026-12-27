import SwiftUI

/// Moves between the pages.
@MainActor
final class Guide {
    fileprivate weak var controller: TalqController?
    private let store: ChatStore

    init(store: ChatStore) { self.store = store }

    func back() {
        guard let controller else { return }
        if controller.viewControllers.count > 1 { controller.popViewController(animated: true) } else { close() }
    }

    func close() { controller?.leave() }
    /// How the clock and battery look over the first page.
    func colorStatusBar(_ style: UIStatusBarStyle) {
        guard let home = controller?.viewControllers.first as? PageHost, home.barStyle != style else { return }
        home.barStyle = style
        UIView.animate(withDuration: 0.2) { home.setNeedsStatusBarAppearanceUpdate() }
    }

    func showChats() { push(ChatsScreen(store: store, guide: self)) }
    func showHelp() { push(HelpScreen(store: store, guide: self)) }
    func open(_ faq: Faq) { push(ArticleScreen(store: store, faq: faq, guide: self)) }

    func open(_ roomId: String, animated: Bool = true) {
        guard store.openThread?.roomId != roomId || controller?.topViewController is ChatHost == false else { return }
        push(ChatHost(chat(store.thread(roomId), writes: false)), animated: animated)
    }

    func newChat() { push(ChatHost(chat(store.newThread(), writes: true))) }

    /// The closed chat makes way, so going back leads to the list.
    func replaceWithNewChat() {
        guard let controller else { return }
        controller.setViewControllers(controller.viewControllers.dropLast() + [ChatHost(chat(store.newThread(), writes: true))], animated: true)
    }

    private func chat(_ thread: ChatThread, writes: Bool) -> AnyView {
        AnyView(Dressed(store: store) { ChatScreen(store: self.store, thread: thread, guide: self, startsWriting: writes) })
    }

    private func push<V: View>(_ view: V) { push(PageHost(AnyView(Dressed(store: store) { view })), animated: true) }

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

/// A chat page, told apart from the others.
final class ChatHost: PageHost {}

/// Gives a page the company's colours, and changes them when the company does.
struct Dressed<Content: View>: View {
    @ObservedObject var store: ChatStore
    @ViewBuilder let content: () -> Content

    var body: some View {
        content().environment(\.look, Look(store.workspace?.primaryColor ?? ""))
    }
}

/// The whole chat, ready to be shown or put inside another screen.
final class TalqController: UINavigationController, UIGestureRecognizerDelegate {
    let guide: Guide
    var onClose: (() -> Void)?
    /// Put inside the app's own screen, which then decides what closing means.
    var onLeave: (() -> Void)?

    init(store: ChatStore, roomId: String?) {
        guide = Guide(store: store)
        super.init(nibName: nil, bundle: nil)
        guide.controller = self
        setNavigationBarHidden(true, animated: false)
        let guide = guide
        viewControllers = [PageHost(AnyView(Dressed(store: store) { HomeScreen(store: store, guide: guide) }))]
        if let roomId { guide.open(roomId, animated: false) }
        // Over the app and not in place of it: apps written in Flutter would
        // take it for going to the background, and some then lock themselves.
        modalPresentationStyle = .overFullScreen
        modalPresentationCapturesStatusBarAppearance = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var childForStatusBarStyle: UIViewController? { topViewController }

    override func viewDidLoad() {
        super.viewDidLoad()
        // without its own bar the system stops the swipe back
        interactivePopGestureRecognizer?.delegate = self
    }

    func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool { viewControllers.count > 1 && transitionCoordinator == nil }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed { onClose?() }
    }

    func leave() {
        if let onLeave { return onLeave() }
        dismiss(animated: true)
    }
}
