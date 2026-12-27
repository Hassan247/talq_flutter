import SwiftUI

/// Our own icons, the same drawings as in the Talq agent app: a thin line on a
/// 24 by 24 square. They are kept as text so the SDK carries no picture files.
struct Icon: Equatable {
    var line = ""
    var fill = ""

    static let chevronLeft = Icon(line: "M14.6 5.6L8.2 12l6.4 6.4")
    static let chevronDown = Icon(line: "M5.8 9.2l6.2 6.2 6.2-6.2")
    static let close = Icon(line: "M6 6l12 12 M18 6L6 18")
    static let plus = Icon(line: "M12 4.8v14.4 M4.8 12h14.4")
    static let send = Icon(line: "M12 19.5v-15 M5.8 10.6 12 4.4l6.2 6.2")
    static let check = Icon(line: "M4.8 12.7l4.7 4.7L19.4 6.9")
    static let checkCheck = Icon(line: "M2.3 12.9l4.2 4.3 8.3-9.3 M11.4 16.9l.4.3 9.7-9.3")
    static let checkCircle = Icon(line: "M19.31 7.29A8.7 8.7 0 1 1 16.71 4.69 M8.3 12.3l2.7 2.7 5-5.5")
    static let clock = Icon(line: "M19.31 7.29A8.7 8.7 0 1 1 16.71 4.69 M12 7.3V12l3.1 2")
    static let alert = Icon(line: "M19.31 7.29A8.7 8.7 0 1 1 16.71 4.69 M12 7.7v5", fill: "M10.75 16.1a1.25 1.25 0 1 0 2.5 0a1.25 1.25 0 1 0 -2.5 0Z")
    static let reply = Icon(line: "M9.3 5.3L3.8 10.8l5.5 5.5 M4.3 10.8h9.5a6.4 6.4 0 0 1 6.4 6.4v1.3")
    static let copy = Icon(line: "M17 8.6a3.4 3.4 0 0 1 3.5 3.4v5a3.5 3.5 0 0 1-3.5 3.5h-5A3.5 3.5 0 0 1 8.5 17v-5A3.5 3.5 0 0 1 12 8.5h1.4 M5.2 15A3 3 0 0 1 3.5 12.3V7A3.5 3.5 0 0 1 7 3.5h5.3A3 3 0 0 1 15 5.2")
    static let trash = Icon(line: "M4.3 6.7h15.4 M8.8 6.5l.5-1.5a2.2 2.2 0 0 1 2.1-1.5h1.2A2.2 2.2 0 0 1 14.7 5l.5 1.5 M6 6.9l.8 10.6a3.2 3.2 0 0 0 3.2 3h4a3.2 3.2 0 0 0 3.2-3l.5-7 M10.2 11.2v5 M13.8 11.2v5")
    static let image = Icon(line: "M15.8 3.4a4.8 4.8 0 0 1 4.8 4.8v7.6a4.8 4.8 0 0 1 -4.8 4.8h-7.6a4.8 4.8 0 0 1 -4.8 -4.8v-7.6a4.8 4.8 0 0 1 4.8 -4.8h3.9 M7.2 8.9a1.6 1.6 0 1 0 3.2 0a1.6 1.6 0 1 0 -3.2 0Z M3.9 17l3.7-3.3a2.1 2.1 0 0 1 2.8 0l1.8 1.7 1.6-1.4a2.1 2.1 0 0 1 2.8.1l3.5 3.3")
    static let camera = Icon(line: "M13.6 4.2h-2.7a2.4 2.4 0 0 0-2 1.1l-.5.8A2 2 0 0 1 6.7 7a3.7 3.7 0 0 0-3.7 3.7V16a4 4 0 0 0 4 4h10a4 4 0 0 0 4-4v-5.3A3.7 3.7 0 0 0 17.3 7 M8.6 13.2a3.4 3.4 0 1 0 6.8 0a3.4 3.4 0 1 0 -6.8 0Z")
    static let paperclip = Icon(line: "M20.2 11.2l-8 8a5 5 0 0 1-7.1-7.1l8.2-8.2a3.3 3.3 0 0 1 4.7 4.7l-8.2 8.2a1.7 1.7 0 0 1-2.4-2.4l7.4-7.4")
    static let document = Icon(line: "M10.2 3H8.7A3.7 3.7 0 0 0 5 6.7v10.6A3.7 3.7 0 0 0 8.7 21h6.6a3.7 3.7 0 0 0 3.7-3.7V8.8L13.7 3.2v2.6a3 3 0 0 0 3 3H19 M8.9 13.2h6.2 M8.9 16.9h3.4")
    static let message = Icon(line: "M14 3.8H8.8a5.2 5.2 0 0 0-5.2 5.2v3.7a5.2 5.2 0 0 0 5.2 5.2h.9l1.3 2.1a1.2 1.2 0 0 0 2 0l1.3-2.1h.9a5.2 5.2 0 0 0 5.2-5.2V9a5.2 5.2 0 0 0-2.5-4.4 M8.7 9.3h6.6 M8.7 12.9h3.7")
    static let write = Icon(line: "M12.7 7.4l-7.4 7.4a2.5 2.5 0 0 0-.7 1.3L4 20l3.9-.6a2.5 2.5 0 0 0 1.3-.7L19.3 8.6a2.4 2.4 0 0 0 0-3.4l-.5-.5a2.4 2.4 0 0 0-3.2-.2 M13.4 20.2h6.4")
    static let search = Icon(line: "M16.84 7.14A7.1 7.1 0 1 1 14.26 4.56 M16 16l4.5 4.5")
    static let star = Icon(fill: "M10.9 3.06A1.2 1.2 0 0 1 13.1 3.06L15.21 7.96A.6.6 0 0 0 15.71 8.32L21.02 8.81A1.2 1.2 0 0 1 21.7 10.91L17.69 14.43A.6.6 0 0 0 17.5 15.01L18.67 20.21A1.2 1.2 0 0 1 16.89 21.51L12.31 18.78A.6.6 0 0 0 11.69 18.78L7.11 21.51A1.2 1.2 0 0 1 5.33 20.21L6.5 15.01A.6.6 0 0 0 6.31 14.43L2.3 10.91A1.2 1.2 0 0 1 2.98 8.81L8.29 8.32A.6.6 0 0 0 8.79 7.96Z")
    static let play = Icon(fill: "M7 5.7c0-1.5 1.6-2.4 2.9-1.6l9.6 6.2c1.2.8 1.2 2.5 0 3.3l-9.6 6.2c-1.3.8-2.9-.1-2.9-1.6Z")
    static let pause = Icon(fill: "M7.2 4.5h1.2a1.6 1.6 0 0 1 1.6 1.6v11.8a1.6 1.6 0 0 1 -1.6 1.6h-1.2a1.6 1.6 0 0 1 -1.6 -1.6v-11.8a1.6 1.6 0 0 1 1.6 -1.6Z M15.6 4.5h1.2a1.6 1.6 0 0 1 1.6 1.6v11.8a1.6 1.6 0 0 1 -1.6 1.6h-1.2a1.6 1.6 0 0 1 -1.6 -1.6v-11.8a1.6 1.6 0 0 1 1.6 -1.6Z")
    static let again = Icon(line: "M4.3 4.3v4.9h4.9 M4.7 9a8.3 8.3 0 1 1-1 4.3")
    static let smilePlus = Icon(line: "M20.4 12a8.4 8.4 0 1 1-8.2-8.4 M8.4 14.3a4.4 4.4 0 0 0 7.2 0 M9.2 9.6v.3 M14.6 9.6v.3 M19 2.8v5.4 M16.3 5.5h5.4")
    static let download = Icon(line: "M12 3.8v11.4 M7.6 11.1l4.4 4.4 4.4-4.4 M4.6 19.9h12.2")
    static let share = Icon(line: "M12 14.8V3.6 M7.9 7.4L12 3.3l4.1 4.1 M7.4 10.6H7a2.2 2.2 0 0 0-2.2 2.2v5.5A2.2 2.2 0 0 0 7 20.5h10a2.2 2.2 0 0 0 2.2-2.2v-5.5a2.2 2.2 0 0 0-1.4-2")
    static let talq = Icon(fill: "M8.08 2.54A6.86 6.86 0 0 0 1.22 9.4L1.22 17.49A0.98 0.98 0 0 0 2.84 18.22L5.07 15.58A6.86 6.86 0 1 0 8.08 2.54ZM15.92 5.48A6.86 6.86 0 0 1 22.78 12.34L22.78 20.43A0.98 0.98 0 0 1 21.16 21.16L18.93 18.52A6.86 6.86 0 1 1 15.92 5.48Z")
    static let info = Icon(line: "M19.31 7.29A8.7 8.7 0 1 1 16.71 4.69 M12 11.4v5", fill: "M10.75 7.9a1.25 1.25 0 1 0 2.5 0a1.25 1.25 0 1 0 -2.5 0Z")
    static let userPlus = Icon(line: "M13.65 6.58A4.2 4.2 0 1 1 11.12 4.05 M2.7 20c.8-3.4 3.5-5.1 7-5.1 1.3 0 2.5.2 3.5.7 M18.2 14.8v6 M15.2 17.8h6")
    static let unlink = Icon(line: "M10.3 6.3l1.5-1.5a4.4 4.4 0 0 1 6.2 0l1.2 1.2a4.4 4.4 0 0 1 0 6.2l-1.5 1.5 M13.7 17.7l-1.5 1.5a4.4 4.4 0 0 1-6.2 0L4.8 18a4.4 4.4 0 0 1 0-6.2l1.5-1.5 M4.7 4.7l1.8 1.8 M17.5 17.5l1.8 1.8")
}

extension Icon {
    /// For the phone's own buttons, which give it their colour.
    func picture(_ size: CGFloat, circle: CGFloat = 0) -> UIImage {
        let side = max(size, circle)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let pen = context.cgContext
            pen.setFillColor(UIColor.black.withAlphaComponent(0.14).cgColor)
            pen.fillEllipse(in: CGRect(x: 0, y: 0, width: circle, height: circle))
            pen.setFillColor(UIColor.black.cgColor)
            pen.translateBy(x: (side - size) / 2, y: (side - size) / 2)
            pen.scaleBy(x: size / 24, y: size / 24)
            pen.setLineWidth(1.8)
            pen.setLineCap(.round)
            pen.setLineJoin(.round)
            pen.addPath(IconPath.of(line))
            pen.strokePath()
            pen.addPath(IconPath.of(fill))
            pen.fillPath(using: .evenOdd)
        }
        .withRenderingMode(.alwaysTemplate)
    }
}

/// An icon in the colour around it.
struct IconView: View {
    let icon: Icon
    var size: CGFloat = 22

    init(_ icon: Icon, _ size: CGFloat = 22) {
        self.icon = icon
        self.size = size
    }

    var body: some View {
        ZStack {
            if !icon.line.isEmpty {
                IconShape(path: icon.line).stroke(style: StrokeStyle(lineWidth: 1.8 * size / 24, lineCap: .round, lineJoin: .round))
            }
            if !icon.fill.isEmpty { IconShape(path: icon.fill).fill(style: FillStyle(eoFill: true)) }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct IconShape: Shape {
    let path: String

    func path(in rect: CGRect) -> Path {
        Path(IconPath.of(path)).applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24))
    }
}

/// Reads the path text of an SVG file.
enum IconPath {
    private static let lock = NSLock()
    private static var known: [String: CGPath] = [:]

    static func of(_ text: String) -> CGPath {
        lock.lock()
        defer { lock.unlock() }
        if let path = known[text] { return path }
        let path = read(text)
        known[text] = path
        return path
    }

    private static func read(_ text: String) -> CGPath {
        let path = CGMutablePath()
        let scanner = Reader(text)
        var at = CGPoint.zero, start = CGPoint.zero, handle: CGPoint?
        var command: Character = "M"
        while let next = scanner.command(after: command) {
            command = next
            let isRelative = command.isLowercase
            func point() -> CGPoint {
                let x = scanner.number(), y = scanner.number()
                return isRelative ? CGPoint(x: at.x + x, y: at.y + y) : CGPoint(x: x, y: y)
            }
            var newHandle: CGPoint?
            switch command.uppercased() {
            case "M":
                at = point()
                start = at
                path.move(to: at)
                command = isRelative ? "l" : "L"
            case "L":
                at = point()
                path.addLine(to: at)
            case "H":
                let x = scanner.number()
                at.x = isRelative ? at.x + x : x
                path.addLine(to: at)
            case "V":
                let y = scanner.number()
                at.y = isRelative ? at.y + y : y
                path.addLine(to: at)
            case "C", "S":
                let first = command.uppercased() == "C" ? point() : handle.map { CGPoint(x: 2 * at.x - $0.x, y: 2 * at.y - $0.y) } ?? at
                let second = point(), end = point()
                path.addCurve(to: end, control1: first, control2: second)
                newHandle = second
                at = end
            case "A":
                let rx = scanner.number(), ry = scanner.number(), turn = scanner.number()
                let isLarge = scanner.flag(), isClockwise = scanner.flag()
                let end = point()
                arc(path, from: at, to: end, rx: rx, ry: ry, turn: turn, isLarge: isLarge, isClockwise: isClockwise)
                at = end
            case "Z":
                path.closeSubpath()
                at = start
            default: return path
            }
            handle = newHandle
        }
        return path
    }

    /// The arc between two points, as in the SVG standard's notes. All of ours are round.
    private static func arc(_ path: CGMutablePath, from a: CGPoint, to b: CGPoint, rx: CGFloat, ry: CGFloat, turn: CGFloat, isLarge: Bool, isClockwise: Bool) {
        let dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2
        let half = hypot(dx, dy)
        guard half > 0, rx > 0 else { return path.addLine(to: b) }
        let r = max(rx, half)
        let away = sqrt(max(0, r * r - half * half)) / half * (isLarge == isClockwise ? -1 : 1)
        let center = CGPoint(x: (a.x + b.x) / 2 + away * dy, y: (a.y + b.y) / 2 - away * dx)
        path.addArc(
            center: center, radius: r, startAngle: atan2(a.y - center.y, a.x - center.x), endAngle: atan2(b.y - center.y, b.x - center.x),
            // y grows downwards here, so the turn is named the other way round
            clockwise: !isClockwise
        )
    }

    private final class Reader {
        private let text: [Character]
        private var i = 0
        init(_ text: String) { self.text = Array(text) }

        private func skip() { while i < text.count, text[i] == " " || text[i] == "," { i += 1 } }

        /// The next command, or the last one again when only numbers follow.
        func command(after last: Character) -> Character? {
            skip()
            guard i < text.count else { return nil }
            guard text[i].isLetter else { return last }
            defer { i += 1 }
            return text[i]
        }

        func flag() -> Bool {
            skip()
            guard i < text.count else { return false }
            defer { i += 1 }
            return text[i] == "1"
        }

        func number() -> CGFloat {
            skip()
            let from = i
            var hasDot = false
            while i < text.count {
                let c = text[i]
                if c == "-", i > from { break }
                if c == "." { if hasDot { break }; hasDot = true } else if c != "-", !c.isNumber { break }
                i += 1
            }
            return CGFloat(Double(String(text[from..<i])) ?? 0)
        }
    }
}
