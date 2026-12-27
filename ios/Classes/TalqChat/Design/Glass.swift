import SwiftUI

extension View {
    /// Apple's liquid glass, or the closest thing on older phones.
    @ViewBuilder
    func glass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(interactive), in: shape)
        } else {
            frosted(in: shape)
        }
        #else
        frosted(in: shape)
        #endif
    }

    /// Glass for what stands in the bar, where the newer systems bring their own.
    @ViewBuilder
    func olderGlass(isShown: Bool) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) { self } else { background { if isShown { Color.clear.frosted(in: Capsule()).transition(.opacity) } } }
        #else
        background { if isShown { Color.clear.frosted(in: Capsule()).transition(.opacity) } }
        #endif
    }

    private func frosted<S: Shape>(in shape: S) -> some View {
        background(.regularMaterial, in: shape)
            .overlay { shape.stroke(Color.primary.opacity(0.08), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
    }

    /// Without the newer systems' own softening at the edges.
    @ViewBuilder
    func plainEdges() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26, *) { scrollEdgeEffectHidden(true, for: .all) } else { self }
        #else
        self
        #endif
    }

    /// Tells how large something turned out.
    func onSize(_ take: @escaping (CGSize) -> Void) -> some View {
        background { GeometryReader { space in Color.clear.preference(key: SizeKey.self, value: space.size) } }
            .onPreferenceChange(SizeKey.self, perform: take)
    }
}

private struct SizeKey: PreferenceKey {
    static let defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        // views beside it count as nothing
        let next = nextValue()
        if next != .zero { value = next }
    }
}

struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.94

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(.quick, value: configuration.isPressed)
    }
}

/// Our main button.
struct BrandButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.look) private var look

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.text(17, .bold))
            .foregroundColor(look.onBrand)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(look.gradient, in: Capsule())
            .opacity(isEnabled ? 1 : 0.4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.quick, value: configuration.isPressed)
    }
}

/// A round glass button for the top of a page.
struct RoundButton: View {
    let name: String
    let icon: Icon
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            IconView(icon, 22).foregroundColor(.primary).frame(width: 44, height: 44).glass(in: Circle(), interactive: true).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }
}

/// Blurs what slides under an edge: a lot at the edge, and less and less
/// further in.
struct EdgeBlur: View {
    var edge: VerticalEdge = .top
    @Environment(\.look) private var look

    var body: some View {
        ZStack {
            // very gentle: what slides under can still be made out
            tint(0.74, 0.46, 0.16)
            BlurStack(isTop: edge == .top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func tint(_ most: Double, _ middle: Double, _ least: Double) -> some View {
        LinearGradient(colors: [most, middle, least, 0].map { look.page.opacity($0) }, startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
    }
}

/// Two thin blurs on top of each other, the stronger one reaching less far in.
/// More of them turn a company's colour into another one.
private struct BlurStack: UIViewRepresentable {
    let isTop: Bool

    func makeUIView(context: Context) -> BlurStackView { BlurStackView(isTop: isTop) }
    func updateUIView(_ view: BlurStackView, context: Context) {}
}

private final class BlurStackView: UIView {
    private struct Sheet {
        let blur = UIVisualEffectView(effect: nil)
        let mask = CAGradientLayer()
        let reach: CGFloat
        let strength: CGFloat
        var dial: UIViewPropertyAnimator?
    }

    private var sheets = [(1.0, 0.03), (0.6, 0.06)].map { Sheet(reach: $0.0, strength: $0.1) }
    private let isTop: Bool

    init(isTop: Bool) {
        self.isTop = isTop
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        for sheet in sheets {
            sheet.mask.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
            sheet.mask.startPoint = CGPoint(x: 0.5, y: isTop ? 0 : 1)
            sheet.mask.endPoint = CGPoint(x: 0.5, y: isTop ? 1 : 0)
            sheet.mask.locations = [0, NSNumber(value: Double(sheet.reach) * 0.55), NSNumber(value: Double(sheet.reach))]
            let holder = UIView()
            holder.layer.addSublayer(sheet.mask)
            sheet.blur.mask = holder
            addSubview(sheet.blur)
        }
        // the system finishes held animations when the app leaves
        NotificationCenter.default.addObserver(self, selector: #selector(turnUp), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { sheets.forEach { $0.dial?.stopAnimation(true) } }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // while a page is still opening, the blur would jump to its full strength
        DispatchQueue.main.async { [weak self] in if self?.window != nil { self?.turnUp() } }
    }

    /// A blur has no strength of its own, so it is held part of the way in.
    @objc private func turnUp() {
        for i in sheets.indices {
            sheets[i].dial?.stopAnimation(true)
            let blur = sheets[i].blur
            blur.effect = nil
            let dial = UIViewPropertyAnimator(duration: 1, curve: .linear) { blur.effect = UIBlurEffect(style: .regular) }
            dial.pausesOnCompletion = true
            dial.fractionComplete = sheets[i].strength
            sheets[i].dial = dial
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for sheet in sheets {
            sheet.blur.frame = bounds
            sheet.blur.mask?.frame = bounds
            sheet.mask.frame = bounds
        }
        CATransaction.commit()
    }
}

/// A message bubble. The last one of a run has a tail at its lower corner.
struct BubbleShape: Shape {
    enum Tail { case none, left, right }
    var tail = Tail.none
    var radius: CGFloat = 19

    func path(in rect: CGRect) -> Path {
        var path = Path(roundedRect: rect, cornerRadius: min(radius, rect.height / 2), style: .continuous)
        guard tail != .none else { return path }
        let x = rect.maxX, y = rect.maxY
        // drawn in the same direction as the rest, so where they overlap stays filled
        path.move(to: CGPoint(x: x, y: y - 20))
        path.addCurve(to: CGPoint(x: x + 6, y: y), control1: CGPoint(x: x, y: y - 9), control2: CGPoint(x: x + 1.5, y: y - 3))
        path.addCurve(to: CGPoint(x: x - 9, y: y - 4.5), control1: CGPoint(x: x + 1, y: y + 0.6), control2: CGPoint(x: x - 5, y: y - 1))
        path.addLine(to: CGPoint(x: x - 18, y: y - 14))
        path.closeSubpath()
        return tail == .right ? path : path.applying(CGAffineTransform(translationX: rect.midX * 2, y: 0).scaledBy(x: -1, y: 1))
    }
}
