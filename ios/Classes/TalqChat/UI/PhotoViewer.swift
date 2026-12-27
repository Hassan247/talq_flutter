import SwiftUI

/// The chat's photos, one at a time. Pinch to look closer, pull down to leave.
struct PhotoViewer: View {
    let photos: [ChatRow]
    let first: String
    let canReply: Bool
    let onReply: (Message) -> Void

    @Environment(\.look) private var look
    @Environment(\.dismiss) private var dismiss
    @State private var page = ""
    @State private var showsBars = true
    @State private var isZoomed = false
    @State private var pull: CGFloat = 0
    @State private var shared: Shared?

    private struct Shared: Identifiable { let id = UUID(); let image: UIImage }

    private var current: Message? { photos.first { $0.id == (page.isEmpty ? first : page) }?.message }

    var body: some View {
        ZStack {
            Color.black.opacity(1 - Double(min(abs(pull) / 500, 0.6))).ignoresSafeArea()
            TabView(selection: $page) {
                ForEach(photos) { row in
                    ZoomImage(url: row.message.shownUrl ?? "", isZoomed: $isZoomed) { withAnimation(.easeOut(duration: 0.2)) { showsBars.toggle() } }.tag(row.id).ignoresSafeArea()
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            .offset(y: pull)
            .simultaneousGesture(pullDown, including: isZoomed ? .subviews : .all)
            if showsBars, pull == 0 { bars.transition(.opacity) }
        }
        .preferredColorScheme(.dark)
        .onAppear { if page.isEmpty { page = first } }
        .sheet(item: $shared) { ShareSheet(items: [$0.image]) }
    }

    private var bars: some View {
        VStack(spacing: 0) {
            HStack {
                RoundButton(name: "Close", icon: .close) { dismiss() }
                Spacer()
                RoundButton(name: "Share", icon: .share) {
                    guard let url = current?.shownUrl else { return }
                    Task { if let image = await ImageStore.shared.image(url, side: 2400) { shared = Shared(image: image) } }
                }
            }
            .overlay {
                if let current {
                    VStack(spacing: 1) {
                        Text(current.isMine ? "You" : current.senderName ?? "Support").font(.fixed(16, .bold))
                        Text("\(Times.day(current.createdAt)), \(Times.clock(current.createdAt))").font(.fixed(13)).foregroundColor(.white.opacity(0.7))
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 56)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            Spacer()
            VStack(alignment: .leading, spacing: 14) {
                if let caption = current?.caption, !caption.isEmpty { Text(caption).font(.text(16.5)).lineLimit(6).frame(maxWidth: .infinity, alignment: .leading) }
                if canReply, let current, !current.isLocal {
                    Button { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { onReply(current) } } label: {
                        HStack(spacing: 8) { IconView(.reply, 20); Text("Reply").font(.text(16, .bold)) }
                            .padding(.horizontal, 18).frame(height: 46).glass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 50)
            .padding(.bottom, 8)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
        }
        .foregroundColor(.white)
    }

    private var pullDown: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { drag in
                // newer systems have their own pull
                if #available(iOS 18, *) { return }
                if drag.translation.height > 0, drag.translation.height > abs(drag.translation.width) * 1.4 || pull > 0 { pull = max(0, drag.translation.height) }
            }
            .onEnded { _ in if pull > 120 { dismiss() } else { withAnimation(.quick) { pull = 0 } } }
    }
}

private struct ZoomImage: UIViewRepresentable {
    let url: String
    @Binding var isZoomed: Bool
    let onTap: () -> Void

    final class ZoomView: UIScrollView, UIScrollViewDelegate {
        let picture = UIImageView()
        private let spinner = UIActivityIndicatorView(style: .large)
        var onZoom: (Bool) -> Void = { _ in }
        var onTap: () -> Void = {}
        var url = ""
        private var size = CGSize.zero

        init() {
            super.init(frame: .zero)
            delegate = self
            maximumZoomScale = 5
            showsVerticalScrollIndicator = false
            showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            picture.contentMode = .scaleAspectFit
            spinner.color = .white
            spinner.startAnimating()
            addSubview(picture)
            addSubview(spinner)
            let twice = UITapGestureRecognizer(target: self, action: #selector(tappedTwice)), once = UITapGestureRecognizer(target: self, action: #selector(tapped))
            twice.numberOfTapsRequired = 2
            once.require(toFail: twice)
            addGestureRecognizer(twice)
            addGestureRecognizer(once)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        func show(_ image: UIImage?) {
            spinner.stopAnimating()
            picture.image = image ?? picture.image
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.size != size {
                size = bounds.size
                zoomScale = 1
                picture.frame = bounds
                contentSize = bounds.size
                spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { picture }
        func scrollViewDidZoom(_ scrollView: UIScrollView) { onZoom(zoomScale > 1.01) }

        @objc private func tapped() { onTap() }

        @objc private func tappedTwice(_ tap: UITapGestureRecognizer) {
            guard zoomScale == 1 else { return setZoomScale(1, animated: true) }
            let point = tap.location(in: picture), side = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
            zoom(to: CGRect(x: point.x - side.width / 2, y: point.y - side.height / 2, width: side.width, height: side.height), animated: true)
        }
    }

    func makeUIView(context: Context) -> ZoomView { ZoomView() }

    func updateUIView(_ view: ZoomView, context: Context) {
        view.onTap = onTap
        view.onZoom = { new in if isZoomed != new { DispatchQueue.main.async { isZoomed = new } } }
        guard view.url != url else { return }
        view.url = url
        if let small = ImageStore.shared.cached(url, PhotoSize.side) { view.show(small) }
        Task { [weak view, url] in
            let image = await ImageStore.shared.image(url, side: 2400)
            if view?.url == url { view?.show(image) }
        }
    }
}
