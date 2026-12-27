import Combine
import SwiftUI

/// Shows a reply over the app while its chat is not open. Everything around
/// the banner still belongs to the app.
@MainActor
final class BannerWindow {
    var isAllowed = true { didSet { if !isAllowed { drop() } } }
    var style = UIUserInterfaceStyle.unspecified
    private let store: ChatStore
    private let onOpen: (Message) -> Void
    private var window: Window?
    private var watching: AnyCancellable?

    private final class Window: UIWindow {
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            guard let hit = super.hitTest(point, with: event), let root = rootViewController?.view else { return nil }
            if #available(iOS 26, *) { return (root as? BannerSpace)?.area.contains(point) == true ? hit : nil }
            return hit === root ? nil : hit
        }
    }

    private final class BannerSpace: UIView { var area = CGRect.zero }

    init(store: ChatStore, onOpen: @escaping (Message) -> Void) {
        self.store = store
        self.onOpen = onOpen
        watching = store.$arrived.removeDuplicates { $0?.id == $1?.id }.receive(on: RunLoop.main).sink { [weak self] in self?.show($0) }
    }

    private func show(_ message: Message?) {
        guard let message, isAllowed else { return hide() }
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }) else { return }
        let window = window ?? Window(windowScene: scene)
        self.window = window
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        window.overrideUserInterfaceStyle = style
        let space = BannerSpace(), root = UIViewController()
        root.view = space
        let page = UIHostingController(rootView: Dressed(store: store) { [store, weak self] in
            Banner(message: message, workspace: store.workspace) {
                store.arrived = nil
                self?.onOpen(message)
            } onDismiss: { store.arrived = nil }
        })
        page.view.backgroundColor = .clear
        root.addChild(page)
        page.view.translatesAutoresizingMaskIntoConstraints = false
        space.addSubview(page.view)
        NSLayoutConstraint.activate([
            page.view.topAnchor.constraint(equalTo: space.safeAreaLayoutGuide.topAnchor), page.view.centerXAnchor.constraint(equalTo: space.centerXAnchor),
            page.view.widthAnchor.constraint(equalTo: space.widthAnchor), page.view.heightAnchor.constraint(equalToConstant: 96),
        ])
        page.didMove(toParent: root)
        window.rootViewController = root
        window.isHidden = false
        window.layoutIfNeeded()
        space.area = page.view.frame
        page.view.transform = CGAffineTransform(translationX: 0, y: -160)
        UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.82, initialSpringVelocity: 0) { page.view.transform = .identity }
        UIAccessibility.post(notification: .announcement, argument: "New message. \(message.preview)")
    }

    /// Takes the banner away at once: the app may be showing a lock or a sign-in page.
    private func drop() {
        store.arrived = nil
        window?.isHidden = true
        window = nil
    }

    private func hide() {
        guard let window, !window.isHidden, let view = window.rootViewController?.view.subviews.first else { return }
        UIView.animate(withDuration: 0.28, delay: 0, options: .curveEaseIn) { view.transform = CGAffineTransform(translationX: 0, y: -160) } completion: { [weak self] _ in
            guard self?.store.arrived == nil else { return }
            window.isHidden = true
            self?.window = nil
        }
    }
}

private struct Banner: View {
    let message: Message
    let workspace: Workspace?
    let onOpen: () -> Void
    let onDismiss: () -> Void
    @State private var pull: CGFloat = 0

    var body: some View {
        HStack(spacing: 12) {
            if let url = message.senderAvatarUrl { Face(name: message.senderName ?? "", url: url, size: 42) } else if let workspace { CompanyMark(workspace: workspace, size: 42) }
            VStack(alignment: .leading, spacing: 2) {
                Text(message.senderName ?? workspace?.name ?? "Support").font(.fixed(16, .bold)).lineLimit(1)
                Text(message.preview).font(.fixed(15)).foregroundColor(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: 500, minHeight: 72)
        .glass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: true)
        .contentShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .offset(y: pull)
        .onTapGesture(perform: onOpen)
        .gesture(DragGesture(minimumDistance: 8).onChanged { pull = min(8, $0.translation.height) }.onEnded { _ in if pull < -14 { onDismiss() } else { withAnimation(.quick) { pull = 0 } } })
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
