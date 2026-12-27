import SwiftUI

struct RemoteImage<Placeholder: View>: View {
    let url: String
    let side: CGFloat
    var contentMode: ContentMode = .fill
    @ViewBuilder let placeholder: (_ failed: Bool) -> Placeholder

    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let image = image ?? ImageStore.shared.cached(url, side) {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                placeholder(failed)
            }
        }
        .task(id: url) {
            failed = false
            let loaded = await ImageStore.shared.image(url, side: side)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { image = loaded }
            failed = loaded == nil
        }
    }
}

/// A round photo, or initials on a shade of the company's colour.
struct Face: View {
    let name: String
    var url: String?
    var size: CGFloat = 40
    @Environment(\.look) private var look

    private var initials: String {
        name.split { " ._-".contains($0) }.prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
    }

    var body: some View {
        ZStack {
            if let url { RemoteImage(url: url, side: size * 3) { _ in letters } } else { letters }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        // a photo on white would have no edge on a white card
        .overlay { if url != nil { Circle().strokeBorder(Color.primary.opacity(0.1), lineWidth: 1) } }
        .accessibilityHidden(true)
    }

    private var letters: some View {
        look.card.overlay(look.soft).overlay {
            Text(initials.isEmpty ? "?" : initials).font(.fixed(size * 0.38, .bold)).foregroundColor(look.accent)
        }
    }
}

/// Some of the team, one over the other.
struct Faces: View {
    let urls: [String]
    var size: CGFloat = 32
    var back: Color?
    @Environment(\.look) private var look

    var body: some View {
        HStack(spacing: -size * 0.28) {
            ForEach(Array(urls.prefix(4).enumerated()), id: \.offset) { _, url in
                Face(name: "", url: url, size: size).padding(2).background(back ?? look.card, in: Circle())
            }
        }
    }
}

/// The company's own mark.
struct CompanyMark: View {
    let workspace: Workspace
    var size: CGFloat = 40

    var body: some View { Face(name: workspace.name, url: workspace.avatarUrl ?? workspace.logoUrl, size: size) }
}

struct Spinner: View {
    var size: CGFloat = 22
    @State private var isTurning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.72)
            .stroke(style: StrokeStyle(lineWidth: size / 9, lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(isTurning ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: isTurning)
            .onAppear { isTurning = true }
            .accessibilityLabel("Loading")
    }
}

/// Holds the place of a photo or a page until it is there.
struct PicturePlaceholder: View {
    let icon: Icon
    var failedText: String?
    @State private var isFaint = false

    var body: some View {
        VStack(spacing: 9) {
            IconView(icon, 26).frame(width: 58, height: 58).background { Circle().opacity(0.12) }
            if let failedText { Text(failedText).font(.text(13.5)) }
        }
        // in the colour of the words around it, whatever it lies on
        .opacity(isFaint && failedText == nil ? 0.35 : 0.65)
        .animation(.easeInOut(duration: 0.8).repeatForever(), value: isFaint)
        .onAppear { isFaint = true }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Grey shapes where words will be.
struct Ghost: View {
    var width: CGFloat?
    var height: CGFloat = 14
    var corner: CGFloat = 7
    @Environment(\.look) private var look
    @State private var isFaint = false

    var body: some View {
        RoundedRectangle(cornerRadius: corner, style: .continuous).fill(look.fillStrong)
            .frame(width: width, height: height)
            .opacity(isFaint ? 0.45 : 1)
            .animation(.easeInOut(duration: 0.8).repeatForever(), value: isFaint)
            .onAppear { isFaint = true }
            .accessibilityHidden(true)
    }
}

/// What to say when there is nothing to show.
struct Notice: View {
    let icon: Icon
    let title: String
    let text: String
    var action: String?
    var onAction: () -> Void = {}
    @Environment(\.look) private var look

    var body: some View {
        VStack(spacing: 8) {
            IconView(icon, 30).foregroundColor(look.accent).frame(width: 72, height: 72).background(look.soft, in: Circle()).padding(.bottom, 6)
            Text(title).font(.text(19, .bold))
            Text(text).font(.text(16)).foregroundColor(.secondary)
            if let action {
                Button(action: onAction) {
                    Text(action).font(.text(16, .bold)).foregroundColor(look.accent).padding(.horizontal, 20).frame(minHeight: 44).background(look.soft, in: Capsule())
                }
                .buttonStyle(PressStyle())
                .padding(.top, 8)
            }
        }
        .multilineTextAlignment(.center)
        .padding(32)
    }
}

/// A white card with soft corners.
extension View {
    func card(_ look: Look) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return background(look.card, in: shape).clipShape(shape).overlay { shape.strokeBorder(look.hair, lineWidth: 0.5) }
    }
}

extension Icon {
    /// As a picture, for the system's menus.
    func image(_ size: CGFloat = 22) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: size, height: size)).image { context in
            let c = context.cgContext
            c.scaleBy(x: size / 24, y: size / 24)
            c.setLineWidth(1.8)
            c.setLineCap(.round)
            c.setLineJoin(.round)
            if !line.isEmpty { c.addPath(IconPath.of(line)); c.strokePath() }
            if !fill.isEmpty { c.addPath(IconPath.of(fill)); c.fillPath(using: .evenOdd) }
        }.withRenderingMode(.alwaysTemplate)
    }
}

/// Opens the system's share sheet.
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        // saving a photo closes an app that has not said why it needs to
        if Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") == nil { sheet.excludedActivityTypes = [.saveToCameraRoll] }
        return sheet
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
