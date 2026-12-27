import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Where a message is written.
struct Composer: View {
    @ObservedObject var draft: Draft
    let thread: ChatThread
    @Binding var focusRequest: Int

    @Environment(\.look) private var look
    @State private var height: CGFloat = 44
    @State private var showsPhotos = false
    @State private var showsCamera = false
    @State private var showsFiles = false

    private static let mostPhotos = 10
    private var words: String { draft.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canSend: Bool { !words.isEmpty || !draft.photos.isEmpty }

    var body: some View {
        VStack(spacing: 9) {
            if let message = draft.answering { answering(message) }
            VStack(spacing: 0) {
                if !draft.photos.isEmpty { waiting }
                line
            }
            .glass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: true)
        }
        .keepsKeyboard()
        .padding(.horizontal, 12)
        .padding(.top, draft.answering == nil ? 6 : 12)
        .animation(.quick, value: draft.answering?.id)
        .animation(.quick, value: draft.photos.map(\.id))
        .animation(.quick, value: canSend)
        .sheet(isPresented: $showsPhotos) { PhotoPicker(limit: Self.mostPhotos - draft.photos.count, onPick: add).ignoresSafeArea() }
        .fullScreenCover(isPresented: $showsCamera) { CameraView { add([$0]) }.ignoresSafeArea() }
        .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.pdf, .image], allowsMultipleSelection: true) { result in
            if case .success(let files) = result { files.forEach(send(file:)) }
        }
    }

    private var line: some View {
        HStack(alignment: .bottom, spacing: 0) {
            plus.padding(7)
            GrowingText(text: $draft.text, height: $height, focusRequest: focusRequest) { add([$0]) }
                .frame(height: height)
                .overlay(alignment: .leading) {
                    if draft.text.isEmpty {
                        Text(draft.photos.isEmpty ? "Message" : "Add a caption").font(.text(17)).foregroundColor(.secondary).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .padding(.leading, 5)
                .padding(.vertical, 4)
            sendButton.padding(7)
        }
        .onChange(of: draft.text) { if !$0.isEmpty { thread.typed() } }
    }

    private var plus: some View {
        Menu {
            Button { showsPhotos = true } label: { MenuLabel("Photos", .image) }
            if CameraView.isAllowed { Button { showsCamera = true } label: { MenuLabel("Camera", .camera) } }
            Button { showsFiles = true } label: { MenuLabel("File", .paperclip) }
        } label: {
            IconView(.plus, 22).foregroundColor(.primary).frame(width: 38, height: 38).background(look.fill, in: Circle()).contentShape(Circle())
        }
        .accessibilityLabel("Add")
    }

    private var sendButton: some View {
        Button(action: send) {
            IconView(.send, 21)
                .foregroundColor(canSend ? look.onBrand : .secondary.opacity(0.6))
                .frame(width: 38, height: 38)
                .background(canSend ? AnyShapeStyle(look.gradient) : AnyShapeStyle(look.fill), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.88))
        .disabled(!canSend)
        .accessibilityLabel("Send")
    }

    private func answering(_ message: Message) -> some View {
        QuoteCard(name: message.isMine ? "You" : message.senderName ?? "Support", text: message.preview, tint: look.accent, back: look.panelCard) { draft.answering = nil }
            .padding(.horizontal, -5)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    /// Photos that go with the message.
    private var waiting: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(draft.photos) { photo in
                    Image(uiImage: photo.image).resizable().scaledToFill()
                        .frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(alignment: .topTrailing) {
                            Button { draft.photos.removeAll { $0.id == photo.id } } label: {
                                IconView(.close, 13).foregroundColor(.white).frame(width: 24, height: 24).background(Color.black.opacity(0.6), in: Circle())
                                    .padding(5).contentShape(Rectangle())
                            }
                            .buttonStyle(PressStyle())
                            .accessibilityLabel("Remove photo")
                        }
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 10)
        }
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    // MARK: Doing things

    private func send() {
        guard canSend else { return }
        Haptics.tap()
        let words = words, answering = draft.answering, photos = draft.photos
        draft.clear()
        if photos.isEmpty { return thread.send(words, answering: answering) }
        // the words go under the last photo, and an answer belongs to the first
        for (i, photo) in photos.enumerated() {
            guard let data = photo.image.jpegData(compressionQuality: 0.82), let path = try? Files.keep(data, as: "photo.jpg") else {
                thread.notice = "One of the photos could not be sent."
                continue
            }
            thread.send(file: path, kind: .image, mimeType: "image/jpeg", caption: i == photos.count - 1 ? words : "", answering: i == 0 ? answering : nil)
        }
    }

    private func add(_ images: [UIImage]) {
        guard !images.isEmpty else { return }
        Task {
            for image in images {
                guard draft.photos.count < Self.mostPhotos else { return thread.notice = "You can send \(Self.mostPhotos) photos at a time." }
                draft.photos.append(Draft.Photo(image: await image.fitted(2048)))
            }
        }
    }

    private func send(file source: URL) {
        let isOpen = source.startAccessingSecurityScopedResource()
        defer { if isOpen { source.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: source) else { return thread.notice = "This file can't be opened." }
        if UTType(filenameExtension: source.pathExtension)?.conforms(to: .image) == true {
            if let image = UIImage(data: data) { add([image]) }
            return
        }
        guard data.count <= 20 << 20 else { return thread.notice = "Files can be up to 20 MB." }
        guard let path = try? Files.keep(data, as: "document.pdf") else { return }
        thread.send(file: path, kind: .pdf, mimeType: "application/pdf", answering: draft.answering)
        draft.answering = nil
    }
}

struct MenuLabel: View {
    let title: String
    let icon: Icon

    init(_ title: String, _ icon: Icon) {
        self.title = title
        self.icon = icon
    }

    var body: some View { Label { Text(title) } icon: { Image(uiImage: icon.image()) } }
}

/// The system's text view, growing with what is written up to six lines. It
/// keeps the keyboard up while sending and accepts pasted pictures.
struct GrowingText: UIViewRepresentable {
    @Binding var text: String
    @Binding var height: CGFloat
    let focusRequest: Int
    let onPasteImage: (UIImage) -> Void

    final class TextView: UITextView {
        var onPasteImage: (UIImage) -> Void = { _ in }
        var onWidth: () -> Void = {}
        private var width: CGFloat = 0

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(paste(_:)), UIPasteboard.general.hasImages { return true }
            return super.canPerformAction(action, withSender: sender)
        }

        override func paste(_ sender: Any?) {
            if UIPasteboard.general.hasImages, !UIPasteboard.general.hasStrings, let image = UIPasteboard.general.image { onPasteImage(image) } else { super.paste(sender) }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if bounds.width != width { width = bounds.width; onWidth() }
        }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: GrowingText
        var focusRequest = 0

        init(_ parent: GrowingText) { self.parent = parent }

        func textViewDidChange(_ view: UITextView) {
            parent.text = view.text
            measure(view)
        }

        func measure(_ view: UITextView) {
            guard view.bounds.width > 0 else { return }
            let line = view.font?.lineHeight ?? 22
            let height = min(max(view.sizeThatFits(CGSize(width: view.bounds.width, height: .infinity)).height, 44), line * 6 + 22)
            guard abs(height - parent.height) > 0.5 else { return }
            DispatchQueue.main.async { withAnimation(.quick) { self.parent.height = height } }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> TextView {
        let view = TextView()
        view.delegate = context.coordinator
        view.font = .text(17)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        view.textContainerInset = UIEdgeInsets(top: 11, left: 0, bottom: 11, right: 0)
        view.textContainer.lineFragmentPadding = 0
        view.showsVerticalScrollIndicator = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.accessibilityLabel = "Message"
        let coordinator = context.coordinator
        view.onWidth = { [weak view] in if let view { coordinator.measure(view) } }
        return view
    }

    func updateUIView(_ view: TextView, context: Context) {
        context.coordinator.parent = self
        view.onPasteImage = onPasteImage
        view.tintColor = UIColor(context.environment.look.accent)
        if view.text != text {
            // finishes any word being corrected, so it can't come back
            if view.markedTextRange != nil { view.unmarkText() }
            view.text = text
            context.coordinator.measure(view)
        }
        if context.coordinator.focusRequest != focusRequest {
            context.coordinator.focusRequest = focusRequest
            DispatchQueue.main.async { view.becomeFirstResponder() }
        }
    }
}

/// The system's photo picker. It needs no permission.
private struct PhotoPicker: UIViewControllerRepresentable {
    let limit: Int
    let onPick: ([UIImage]) -> Void

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        let onPick: ([UIImage]) -> Void
        init(_ onPick: @escaping ([UIImage]) -> Void) { self.onPick = onPick }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            picker.dismiss(animated: true)
            Task { @MainActor in
                var images: [UIImage] = []
                for result in results {
                    if let image = await Self.load(result.itemProvider) { images.append(image) }
                }
                onPick(images)
            }
        }

        private static func load(_ item: NSItemProvider) async -> UIImage? {
            await withCheckedContinuation { done in
                item.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in done.resume(returning: data.flatMap(UIImage.init)) }
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(onPick) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = max(1, limit)
        config.preferredAssetRepresentationMode = .compatible
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: PHPickerViewController, context: Context) {}
}

private struct CameraView: UIViewControllerRepresentable {
    let onTake: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss

    /// An app that has not said why it needs the camera is closed by the system.
    static var isAllowed: Bool {
        UIImagePickerController.isSourceTypeAvailable(.camera) && Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") != nil
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraView
        init(_ parent: CameraView) { self.parent = parent }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onTake(image) }
            parent.dismiss()
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}
}
