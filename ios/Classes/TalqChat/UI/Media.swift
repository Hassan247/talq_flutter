import AVFoundation
import SwiftUI

enum PhotoSize {
    static let width: CGFloat = 270
    /// In pixels, as it is kept.
    static let side: CGFloat = 900

    /// Every photo is as wide as the next. Very tall ones are cut to fit.
    static func height(of image: UIImage) -> CGFloat { min(max(width * image.size.height / max(image.size.width, 1), 140), 360) }
}

private struct PhotoSpaceKey: EnvironmentKey { static let defaultValue: Namespace.ID? = nil }

extension EnvironmentValues {
    /// Lets a photo grow out of its place in the chat when it is opened.
    var photoSpace: Namespace.ID? {
        get { self[PhotoSpaceKey.self] }
        set { self[PhotoSpaceKey.self] = newValue }
    }
}

/// A photo that fills its bubble. The time sits on the picture, or under it
/// beside the caption.
struct PhotoBubble<Quoted: View>: View {
    let row: ChatRow
    let ink: Color
    let link: Color
    let fill: AnyShapeStyle
    let tail: BubbleShape.Tail
    let onOpen: (() -> Void)?
    @ViewBuilder let quoted: Quoted

    @Environment(\.look) private var look
    @Environment(\.photoSpace) private var space
    @State private var loaded: CGFloat?

    private var message: Message { row.message }
    private var url: String { message.shownUrl ?? "" }
    private var hasCaption: Bool { !message.caption.isEmpty }
    private var isFramed: Bool { hasCaption || message.quote != nil }
    private var height: CGFloat { loaded ?? ImageStore.shared.cached(url, PhotoSize.side).map(PhotoSize.height) ?? 202 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
        VStack(alignment: .leading, spacing: 0) {
            if message.quote != nil { quoted.padding(.horizontal, 14).padding(.top, 9).padding(.bottom, 6) }
            photo
            if hasCaption { caption }
        }
        .foregroundColor(ink)
        .frame(width: PhotoSize.width)
        .clipShape(shape)
        .background { if isFramed { BubbleShape(tail: tail).fill(fill) } }
        .overlay { if !isFramed { shape.strokeBorder(look.hair) } }
        .task(id: url) {
            guard let image = await ImageStore.shared.image(url, side: PhotoSize.side) else { return }
            loaded = PhotoSize.height(of: image)
        }
    }

    private var photo: some View {
        RemoteImage(url: url, side: PhotoSize.side) { failed in
            look.fillStrong.overlay { PicturePlaceholder(icon: .image, failedText: failed ? "Photo didn't load" : nil) }
        }
        .frame(width: PhotoSize.width, height: height)
        .clipped()
        .overlay(alignment: .bottom) {
            if !hasCaption {
                stamp
                    .foregroundColor(.white)
                    .padding(.trailing, 12)
                    .padding(.bottom, message.reactions.isEmpty ? 8 : 15)
                    .frame(maxWidth: .infinity, minHeight: 64, alignment: .bottomTrailing)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom))
            }
        }
        .overlay {
            if message.delivery == .sending { Spinner().foregroundColor(.white).padding(12).background(Color.black.opacity(0.4), in: Circle()) }
        }
        .contentShape(Rectangle())
        .growsFrom(row.id, onOpen == nil ? nil : space)
        .onTapGesture { onOpen?() }
        .accessibilityElement()
        .accessibilityLabel("Photo")
        .accessibilityAddTraits(.isButton)
    }

    private var caption: some View {
        // clear room at the end of the last line, where the time goes
        let time = Times.clock(message.createdAt).replacingOccurrences(of: " ", with: "\u{00A0}") + (row.side == .mine ? String(repeating: "\u{00A0}", count: 5) : "")
        return (Text(Linked.text(message.caption, link: link)).font(.text(16.5)) + Text("  \(time)").font(.text(12.5)).foregroundColor(.clear))
            .tint(link)
            .accessibilityLabel(message.caption)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .bottomTrailing) { stamp.opacity(0.75) }
            .padding(.horizontal, 13)
            .padding(.top, 8)
            .padding(.bottom, message.reactions.isEmpty ? 9 : 15)
    }

    private var stamp: some View {
        HStack(spacing: 4) {
            Text(Times.clock(message.createdAt)).font(.text(12.5))
            if row.side == .mine { Receipt(delivery: message.delivery, seen: hasCaption ? ink : .white) }
        }
    }
}

extension View {
    @ViewBuilder
    func growsFrom(_ id: String, _ space: Namespace.ID?) -> some View {
        if #available(iOS 18, *), let space { matchedTransitionSource(id: id, in: space) } else { self }
    }

    @ViewBuilder
    func grows(from id: String, _ space: Namespace.ID) -> some View {
        if #available(iOS 18, *) { navigationTransition(.zoom(sourceID: id, in: space)) } else { self }
    }
}

/// A document in the chat: the top of its first page, then what it is.
struct DocumentTile: View {
    let message: Message
    let ink: Color
    let onOpen: () -> Void

    @State private var loaded: DocumentStore.Preview?
    @State private var failed = false

    static let width: CGFloat = 242

    private var url: String { message.shownUrl ?? "" }
    private var preview: DocumentStore.Preview? { loaded ?? DocumentStore.shared.cached(url) }
    private var showsPage: Bool { !failed && (preview == nil || preview?.page != nil) }

    private var details: String {
        if message.delivery == .sending { return "Sending…" }
        guard let preview else { return "PDF" }
        return [
            preview.pages > 0 ? "\(preview.pages) \(preview.pages == 1 ? "page" : "pages")" : nil,
            preview.bytes > 0 ? preview.bytes.formatted(.byteCount(style: .file)) : nil, "PDF",
        ].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 9) {
                if showsPage { page }
                HStack(spacing: 11) {
                    IconView(.document, 22).frame(width: 40, height: 40).background(ink.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Document").font(.text(16, .semibold))
                        Text(details).font(.text(13.5)).opacity(0.75).lineLimit(1)
                    }
                }
            }
            .frame(width: showsPage ? Self.width : nil, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Document, \(details)")
        .accessibilityAddTraits(.isButton)
        .task(id: url) {
            let new = await DocumentStore.shared.preview(url)
            guard !Task.isCancelled else { return }
            if let new { loaded = new }
            failed = new == nil && preview == nil
        }
    }

    private var page: some View {
        Color.white.opacity(preview?.page == nil ? 0.08 : 1)
            .overlay(alignment: .top) { if let page = preview?.page { Image(uiImage: page).resizable().aspectRatio(contentMode: .fill) } }
            .overlay { if preview == nil { PicturePlaceholder(icon: .document) } }
            .frame(width: Self.width + 18, height: 158)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            // close to the bubble's edge on three sides
            .padding(.horizontal, -9)
            .padding(.top, message.quote == nil ? -4 : 0)
    }
}

/// Plays one voice message at a time.
@MainActor
final class VoicePlayback: ObservableObject {
    static let shared = VoicePlayback()

    @Published private(set) var playing: String?
    @Published private(set) var isPaused = false
    @Published private(set) var progress = 0.0
    @Published private(set) var rate: Float = 1
    @Published private(set) var lengths: [String: TimeInterval] = [:]
    private var player: AVPlayer?
    private var watch: Any?
    private var ending: NSObjectProtocol?

    func toggle(_ message: Message) {
        if playing == message.id, let player {
            if isPaused { player.playImmediately(atRate: rate) } else { player.pause() }
            isPaused.toggle()
            return
        }
        guard let url = message.shownUrl.flatMap(URL.init) else { return }
        stop()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        let player = AVPlayer(url: url)
        self.player = player
        playing = message.id
        isPaused = false
        watch = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, let length = self.lengths[message.id], length > 0 else { return }
                self.progress = min(1, time.seconds / length)
            }
        }
        ending = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: player.currentItem, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
        player.playImmediately(atRate: rate)
    }

    func seek(_ message: Message, to part: Double) {
        guard playing == message.id, let length = lengths[message.id] else { return }
        progress = part
        player?.seek(to: CMTime(seconds: length * part, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func nextRate() {
        rate = rate == 1 ? 1.5 : rate == 1.5 ? 2 : 1
        if !isPaused { player?.rate = rate }
    }

    func stop() {
        guard player != nil else { return }
        player?.pause()
        if let watch { player?.removeTimeObserver(watch) }
        if let ending { NotificationCenter.default.removeObserver(ending) }
        watch = nil
        ending = nil
        player = nil
        playing = nil
        progress = 0
        isPaused = false
        // gives the sound back to whatever else was playing
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func measure(_ message: Message) async {
        guard lengths[message.id] == nil, let url = message.shownUrl.flatMap(URL.init) else { return }
        let asset = AVURLAsset(url: url)
        await asset.loadValues(forKeys: ["duration"])
        let seconds = asset.duration.seconds
        if seconds.isFinite, seconds > 0 { lengths[message.id] = seconds }
    }
}

struct VoicePlayer: View {
    let message: Message
    let ink: Color
    @ObservedObject private var playback = VoicePlayback.shared

    init(message: Message, ink: Color) {
        self.message = message
        self.ink = ink
    }

    private var isMine: Bool { playback.playing == message.id }

    /// A steady shape for each message, standing in for its sound.
    private var bars: [CGFloat] {
        var seed = message.id.utf8.reduce(UInt64(5381)) { $0 &* 33 &+ UInt64($1) }
        return (0..<28).map { i in
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let noise = CGFloat(seed >> 40 & 0xFF) / 255
            return 0.22 + 0.78 * noise * (0.55 + 0.45 * abs(sin(CGFloat(i) * 0.7)))
        }
    }

    var body: some View {
        let isPlaying = isMine && !playback.isPaused
        HStack(spacing: 10) {
            Button { Haptics.tap(); playback.toggle(message) } label: {
                IconView(isPlaying ? .pause : .play, 20).frame(width: 38, height: 38).background(ink.opacity(0.15), in: Circle())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(isPlaying ? "Pause" : "Play voice message")
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 2) {
                    ForEach(Array(bars.enumerated()), id: \.offset) { i, bar in
                        Capsule().frame(width: 3, height: 24 * bar).opacity(isMine && Double(i) / 28 < playback.progress ? 1 : 0.4)
                    }
                }
                .frame(width: 138, height: 24)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onEnded { playback.seek(message, to: min(1, max(0, $0.location.x / 138))) })
                .accessibilityHidden(true)
                HStack {
                    let length = playback.lengths[message.id]
                    Text(length.map { Times.length(isMine ? $0 * playback.progress : $0) } ?? "0:00").monospacedDigit()
                    Spacer()
                    if isMine {
                        Button("\(playback.rate.formatted())×") { playback.nextRate() }.buttonStyle(.plain).font(.text(13, .bold)).accessibilityLabel("Speed")
                    }
                }
                .font(.text(13))
                .opacity(0.85)
                .frame(width: 138)
            }
        }
        .task(id: message.id) { await playback.measure(message) }
    }
}
