import SwiftUI

/// Red, green and blue from 0 to 1, for working out shades.
struct Tone: Equatable {
    var r: Double, g: Double, b: Double

    init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }

    init(_ hex: UInt32) { self.init(Double(hex >> 16 & 255) / 255, Double(hex >> 8 & 255) / 255, Double(hex & 255) / 255) }

    /// #RRGGBB or #RGB
    init?(css: String) {
        var text = css.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespacesAndNewlines))
        if text.count == 3 { text = text.map { "\($0)\($0)" }.joined() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        self.init(value)
    }

    static let white = Tone(1, 1, 1), black = Tone(0, 0, 0)

    func mixed(_ other: Tone, _ part: Double) -> Tone {
        Tone(r + (other.r - r) * part, g + (other.g - g) * part, b + (other.b - b) * part)
    }

    private var light: Double {
        func line(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * line(r) + 0.7152 * line(g) + 0.0722 * line(b)
    }

    /// From 1, the same, to 21, black on white.
    func contrast(_ other: Tone) -> Double {
        let (a, b) = (light, other.light)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Moved towards `end` until it can be read on `back`.
    func readable(on back: Tone, towards end: Tone, atLeast: Double) -> Tone {
        var part = 0.0
        while part < 1, mixed(end, part).contrast(back) < atLeast { part += 0.04 }
        return mixed(end, min(part, 1))
    }

    func ui(_ alpha: Double = 1) -> UIColor { UIColor(red: r, green: g, blue: b, alpha: alpha) }
}

/// Every colour of the chat, worked out from the company's own.
struct Look: Equatable {
    let brand: Color
    let brandTop: Color
    let onBrand: Color
    /// The brand as text and icons on the page.
    let accent: Color
    let soft: Color
    /// The same, on a card and with nothing showing through: glass makes see-through colours solid.
    let softCard: Color
    let page: Color
    let card: Color
    let incoming: Color
    let panel: Color
    let panelCard: Color
    let hair: Color
    let fill: Color
    let fillStrong: Color
    let linkOnBrand: Color
    /// The band of colour at the top of the first page, and the words on it.
    let hero: Color
    let heroTop: Color
    let onHero: Color
    private let heroInk: (light: Bool, dark: Bool)
    let late = Self.pair(Tone(0xBF2418), Tone(0xFF8478))
    let star = Self.pair(Tone(0xF5A300), Tone(0xFFB72B))

    static func == (a: Look, b: Look) -> Bool { a.source == b.source }
    private let source: Tone

    init(_ css: String) {
        let brand = Tone(css: css) ?? Tone(0x151515)
        source = brand
        let lightPage = Tone(0xFAFBFB).mixed(brand, 0.018), darkPage = Tone(0x0D0F10).mixed(brand, 0.045)
        // a very dark brand would disappear into a dark page
        let onDark = brand.readable(on: darkPage, towards: .white, atLeast: 1.9)
        let ink = brand.contrast(.white) >= 3 ? Tone.white : Tone(0x10151A)
        let darkInk = onDark.contrast(.white) >= 3 ? Tone.white : Tone(0x10151A)
        self.brand = Self.pair(brand, onDark)
        brandTop = Self.pair(brand.mixed(.white, 0.13), onDark.mixed(.white, 0.1))
        onBrand = Self.pair(ink, darkInk)
        accent = Self.pair(brand.readable(on: .white, towards: .black, atLeast: 4.5), brand.readable(on: darkPage, towards: .white, atLeast: 6))
        soft = Self.pair(brand, onDark.mixed(.white, 0.25), 0.1, 0.2)
        page = Self.pair(lightPage, darkPage)
        softCard = Self.pair(Tone.white.mixed(brand, 0.1), Tone(0x171A1C).mixed(brand, 0.05).mixed(onDark.mixed(.white, 0.25), 0.2))
        card = Self.pair(.white, Tone(0x171A1C).mixed(brand, 0.05))
        incoming = Self.pair(Tone(0xEAECEE).mixed(brand, 0.045), Tone(0x26292C).mixed(brand, 0.07))
        panel = Self.pair(Tone(0xF1F3F4).mixed(brand, 0.03), Tone(0x1F2224).mixed(brand, 0.05))
        panelCard = Self.pair(Tone(0xE2E5E7).mixed(brand, 0.045), Tone(0x141718).mixed(brand, 0.05))
        let shade = Tone(0x14181C).mixed(brand, 0.15), shine = Tone(0xEEF2F4)
        hair = Self.pair(shade, shine, 0.1, 0.1)
        fill = Self.pair(shade, shine, 0.07, 0.08)
        fillStrong = Self.pair(shade, shine, 0.13, 0.15)
        linkOnBrand = onBrand
        // calmer at night, where a full band of colour would glare
        let night = onDark.mixed(darkPage, 0.42)
        heroInk = (brand.contrast(.white) >= 3, night.contrast(.white) >= 3)
        hero = Self.pair(brand, night)
        heroTop = Self.pair(brand.mixed(.white, 0.16), night.mixed(.white, 0.08))
        onHero = Self.pair(ink, heroInk.dark ? .white : Tone(0x10151A))
    }

    /// Whether the clock and battery over the band of colour should be white.
    func heroHasWhiteInk(_ scheme: ColorScheme) -> Bool { scheme == .dark ? heroInk.dark : heroInk.light }

    private static func pair(_ light: Tone, _ dark: Tone, _ lightAlpha: Double = 1, _ darkAlpha: Double = 1) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .dark ? dark.ui(darkAlpha) : light.ui(lightAlpha) })
    }

    var gradient: LinearGradient { LinearGradient(colors: [brandTop, brand], startPoint: .top, endPoint: .bottom) }
}

private struct LookKey: EnvironmentKey { static let defaultValue = Look("#151515") }

extension EnvironmentValues {
    var look: Look {
        get { self[LookKey.self] }
        set { self[LookKey.self] = newValue }
    }
}

/// Every text is in the phone's own rounded letters.
extension Font {
    enum Weighted {
        case regular, semibold, bold
        var weight: Font.Weight { self == .regular ? .medium : self == .semibold ? .semibold : .bold }
        var uiWeight: UIFont.Weight { self == .regular ? .medium : self == .semibold ? .semibold : .bold }
    }

    /// Follows the reader's own text size.
    static func text(_ size: CGFloat, _ weight: Weighted = .regular) -> Font { fixed(UIFontMetrics.default.scaledValue(for: size), weight) }

    static func title(_ size: CGFloat) -> Font { fixed(UIFontMetrics(forTextStyle: .title1).scaledValue(for: size), .bold) }

    /// For places with no room to grow.
    static func fixed(_ size: CGFloat, _ weight: Weighted = .regular) -> Font { .system(size: size, weight: weight.weight, design: .rounded) }
}

extension UIFont {
    static func text(_ size: CGFloat, _ weight: Font.Weighted = .regular) -> UIFont {
        let font = UIFont.systemFont(ofSize: size, weight: weight.uiWeight)
        let round = font.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: size) } ?? font
        return UIFontMetrics.default.scaledFont(for: round)
    }

    /// A page's title in the phone's own bar, which has no room to grow.
    static var bar: UIFont {
        let font = UIFont.systemFont(ofSize: 17, weight: .bold)
        return font.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 17) } ?? font
    }
}

extension Animation {
    static let quick = Animation.spring(response: 0.3, dampingFraction: 0.86)
    static let bounce = Animation.spring(response: 0.36, dampingFraction: 0.7)
    static let soft = Animation.spring(response: 0.42, dampingFraction: 1)
    /// How the keyboard moves.
    static let keyboard = Animation.interpolatingSpring(mass: 3, stiffness: 1000, damping: 500, initialVelocity: 0)
}

@MainActor
enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func firm() { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
    static func done() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func failed() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
}

enum Times {
    static func clock(_ date: Date) -> String { date.formatted(date: .omitted, time: .shortened) }

    /// Today, Yesterday, Monday, or 3 December
    static func day(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day ?? 0
        if days < 7 { return date.formatted(.dateTime.weekday(.wide)) }
        let isThisYear = calendar.isDate(date, equalTo: Date(), toGranularity: .year)
        return date.formatted(isThisYear ? .dateTime.day().month(.wide) : .dateTime.day().month(.wide).year())
    }

    /// For lists: a time today, then a day, then a date.
    static func short(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return clock(date) }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if Date().timeIntervalSince(date) < 6 * 86_400 { return date.formatted(.dateTime.weekday(.abbreviated)) }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }

    static func length(_ seconds: TimeInterval) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
}
